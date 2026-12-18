@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import VideoToolbox

public enum VideoEncodePreset: String, CaseIterable, Identifiable, Sendable {
    case masterProRes422HQ = "master_prores422hq_709"
    case reviewH264 = "review_h264_709"
    /// 10-bit HEVC: smaller than H.264 for the same picture, and smoother in skies (N33).
    case reviewHEVC = "review_hevc_709"

    public var id: String { rawValue }

    /// H.264 and HEVC are copies to share: an odd size is padded, and a variable rate can become 24 fps.
    public var isDelivery: Bool { self != .masterProRes422HQ }

    public var fileExtension: String {
        self == .masterProRes422HQ ? "mov" : "mp4"
    }

    public var outputPixelFormat: OSType {
        switch self {
        case .masterProRes422HQ: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        case .reviewH264: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case .reviewHEVC: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        }
    }

    /// The codec as the export receipt and the reopened file name it.
    public var codecName: String {
        switch self {
        case .masterProRes422HQ: "prores422hq"
        case .reviewH264: "h264_high"
        case .reviewHEVC: "hevc_main10"
        }
    }

    public var bitDepth: Int { self == .reviewH264 ? 8 : 10 }

    /// The average bits per second of a copy to share; ProRes has none.
    public func averageBitRate(width: Int, height: Int, fps: Double) -> Int? {
        switch self {
        case .masterProRes422HQ: nil
        case .reviewH264: max(4_000_000, Int((Double(width * height) * fps * 0.12).rounded()))
        case .reviewHEVC: max(2_500_000, Int((Double(width * height) * fps * 0.07).rounded()))
        }
    }

    var codec: AVVideoCodecType {
        switch self {
        case .masterProRes422HQ: .proRes422HQ
        case .reviewH264: .h264
        case .reviewHEVC: .hevc
        }
    }

    var fileType: AVFileType { self == .masterProRes422HQ ? .mov : .mp4 }

    var codecFourCC: FourCharCode {
        switch self {
        case .masterProRes422HQ: kCMVideoCodecType_AppleProRes422HQ
        case .reviewH264: kCMVideoCodecType_H264
        case .reviewHEVC: kCMVideoCodecType_HEVC
        }
    }
}

public enum VideoEncodeTiming: Sendable {
    case preserveSource
    case cfrSampleHold(numerator: Int32, denominator: Int32)
}

public struct VideoEncodeOptions: Sendable {
    public let width: Int
    public let height: Int
    public let contentWidth: Int
    public let contentHeight: Int
    public let range: CMTimeRange
    public let preset: VideoEncodePreset
    public let preserveAudio: Bool
    public let expectedFrameRateNumerator: Int32
    public let expectedFrameRateDenominator: Int32
    public let timing: VideoEncodeTiming
    public let sourcePixelFormat: OSType

    public init(
        width: Int,
        height: Int,
        range: CMTimeRange,
        preset: VideoEncodePreset,
        preserveAudio: Bool = true,
        expectedFrameRateNumerator: Int32 = 30,
        expectedFrameRateDenominator: Int32 = 1,
        timing: VideoEncodeTiming = .preserveSource,
        sourcePixelFormat: OSType = kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,
        contentWidth: Int? = nil,
        contentHeight: Int? = nil
    ) {
        self.width = width
        self.height = height
        self.contentWidth = contentWidth ?? width
        self.contentHeight = contentHeight ?? height
        self.range = range
        self.preset = preset
        self.preserveAudio = preserveAudio
        self.expectedFrameRateNumerator = expectedFrameRateNumerator
        self.expectedFrameRateDenominator = expectedFrameRateDenominator
        self.timing = timing
        self.sourcePixelFormat = sourcePixelFormat
    }
}

public struct VideoEncodedSample: Sendable {
    public let pts: CMTime
    public let duration: CMTime
}

public struct VideoEncodedAudio: Sendable {
    public let sampleRate: Int32
    public let channels: UInt32
    public let samplesAppended: Int64
    public let sourceCodec: FourCharCode
    public let outputCodec: FourCharCode
    public let startRoundingDisplacement: CMTime
    public let endRoundingDisplacement: CMTime
}

public struct VideoEncodingResult: Sendable {
    public let duration: CMTime
    public let samples: [VideoEncodedSample]
    public let audio: VideoEncodedAudio?
    public let averageBitrate: Double?
    public let outputSHA256: String
    public var frameCount: Int { samples.count }
}

public enum VideoEncodingError: LocalizedError {
    case unsupported(String)
    case resourceLimit(String)
    case read(String)
    case write(String)
    case validation(String)

    public var errorDescription: String? {
        switch self {
        case let .unsupported(message), let .resourceLimit(message), let .read(message),
             let .write(message), let .validation(message):
            message
        }
    }
}

private let maximumSampleCount = 108_000

private func checkCancellation(_ isCancelled: () -> Bool) throws {
    if isCancelled() || Task.isCancelled { throw CancellationError() }
}

// The former synchronous AVFoundation queries returned an empty value when loading failed.
// Keep that outcome so the existing checks report the failure, but let cancellation through.
private func loaded<Value>(or fallback: Value, _ query: () async throws -> Value) async throws -> Value {
    do { return try await query() } catch {
        if Task.isCancelled { throw CancellationError() }
        return fallback
    }
}

private func exact(_ value: CMTime, on scale: Int32) throws -> CMTime {
    guard value.isNumeric, scale > 0 else {
        throw VideoEncodingError.unsupported("A presentation timestamp is invalid.")
    }
    let converted = value.convertScale(scale, method: .roundTowardZero)
    guard converted.isNumeric, CMTimeCompare(converted, value) == 0 else {
        throw VideoEncodingError.resourceLimit("An exact presentation time does not fit the selected media timescale.")
    }
    return converted
}

private func gcd(_ left: Int64, _ right: Int64) -> Int64 {
    var a = left
    var b = right
    while b > 0 {
        let remainder = a % b
        a = b
        b = remainder
    }
    return a
}

private func commonTimeScale(_ video: Int32, _ audio: Int32?) throws -> Int32 {
    guard video > 0 else { throw VideoEncodingError.unsupported("The source video timescale is invalid.") }
    guard let audio else { return video }
    let v = Int64(video)
    let a = Int64(audio)
    let result = v / gcd(v, a) * a
    guard result <= Int32.max else {
        throw VideoEncodingError.resourceLimit("A common exact movie/audio timescale exceeds the supported range.")
    }
    return Int32(result)
}

/// The sound an export writes. Mono and stereo at 44.1 or 48 kHz keep their rate and channels.
/// Anything else, such as surround, four camera channels or 32 and 96 kHz, is mixed to 48 kHz stereo.
struct AudioFormat {
    let rate: Int32
    let channels: UInt32
    let codec: FourCharCode
    let isConverted: Bool

    init(formats: [CMFormatDescription]) throws {
        guard let first = formats.first,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(first)?.pointee,
              stream.mSampleRate > 0, stream.mChannelsPerFrame > 0 else {
            throw VideoEncodingError.unsupported("This video’s sound can’t be read. Turn off Preserve source audio to export without it.")
        }
        codec = stream.mFormatID
        isConverted = !Self.isPlain(formats)
        rate = isConverted ? 48_000 : Int32(stream.mSampleRate)
        channels = isConverted ? min(stream.mChannelsPerFrame, 2) : stream.mChannelsPerFrame
    }

    /// Whether every part is AAC or PCM with one or two ordinary channels at 44.1 or 48 kHz.
    static func isPlain(_ formats: [CMFormatDescription]) -> Bool {
        guard let first = formats.first,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(first)?.pointee,
              [kAudioFormatLinearPCM, kAudioFormatMPEG4AAC].contains(stream.mFormatID),
              stream.mSampleRate == 44_100 || stream.mSampleRate == 48_000,
              stream.mChannelsPerFrame == 1 || stream.mChannelsPerFrame == 2 else { return false }
        return formats.allSatisfy { format in
            guard let details = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                  details.mFormatID == stream.mFormatID, details.mSampleRate == stream.mSampleRate,
                  details.mChannelsPerFrame == stream.mChannelsPerFrame else { return false }
            guard let layout = CMAudioFormatDescriptionGetChannelLayout(format, sizeOut: nil)?.pointee else { return true }
            let tag = layout.mChannelLayoutTag
            return tag == (details.mChannelsPerFrame == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo)
                || tag == kAudioChannelLayoutTag_UseChannelDescriptions
                || tag == (kAudioChannelLayoutTag_DiscreteInOrder | details.mChannelsPerFrame)
        }
    }

    var readerSettings: [String: Any] {
        let format: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        guard isConverted else { return format }
        return format.merging([AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]) { _, value in value }
    }

    func writerSettings(preset: VideoEncodePreset) -> [String: Any] {
        var settings: [String: Any] = [AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
        if preset == .masterProRes422HQ {
            settings.merge(readerSettings) { _, value in value }
        } else {
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = channels == 1 ? 96_000 : 192_000
        }
        return settings
    }
}

private final class AudioReader {
    let format: AudioFormat
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    let clipStart: CMTime
    let clipEnd: CMTime
    let startDisplacement: CMTime
    let endDisplacement: CMTime
    private(set) var samplesAppended: Int64 = 0
    private var priorEnd: Int64?

    init(asset: AVAsset, track: AVAssetTrack, formats: [CMFormatDescription], range: CMTimeRange) throws {
        format = try AudioFormat(formats: formats)
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: format.readerSettings)
        output.alwaysCopiesSampleData = false
        // Decode the stream with its original attachments. Set neither a reader
        // trim nor a writer trim for AAC priming already consumed here.
        guard reader.canAdd(output) else { throw VideoEncodingError.unsupported("Could not decode source audio to PCM.") }
        reader.add(output)
        clipStart = range.start.convertScale(format.rate, method: .roundHalfAwayFromZero)
        clipEnd = range.end.convertScale(format.rate, method: .roundHalfAwayFromZero)
        startDisplacement = CMTimeSubtract(clipStart, range.start)
        endDisplacement = CMTimeSubtract(clipEnd, range.end)
        guard clipStart.isNumeric, clipEnd.isNumeric, clipEnd > clipStart else {
            throw VideoEncodingError.unsupported("The range contains no audio sample interval.")
        }
        guard reader.startReading() else { throw reader.error ?? VideoEncodingError.read("Audio decoding could not start.") }
    }

    func next(isCancelled: () -> Bool) throws -> CMSampleBuffer? {
        while let buffer = output.copyNextSampleBuffer() {
            try checkCancellation(isCancelled)
            if CMSampleBufferGetNumSamples(buffer) == 0 { continue }
            guard let formatDescription = CMSampleBufferGetFormatDescription(buffer),
                  let stream = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription)?.pointee,
                  stream.mFormatID == kAudioFormatLinearPCM, stream.mBitsPerChannel == 24,
                  stream.mSampleRate == Double(format.rate), stream.mChannelsPerFrame == format.channels else {
                throw VideoEncodingError.validation("Decoded audio differs from the required 24-bit source-rate PCM format.")
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
            let clock = pts.convertScale(format.rate, method: .roundHalfAwayFromZero)
            let audiblePTS = CMSampleBufferGetOutputPresentationTimeStamp(buffer)
            let audibleDuration = CMSampleBufferGetOutputDuration(buffer)
            let audibleStart = audiblePTS.convertScale(format.rate, method: .roundHalfAwayFromZero)
            let audibleEnd = CMTimeAdd(audiblePTS, audibleDuration)
                .convertScale(format.rate, method: .roundHalfAwayFromZero)
            let count = Int64(CMSampleBufferGetNumSamples(buffer))
            guard clock.isNumeric, audibleStart.isNumeric, audibleEnd.isNumeric, count > 0 else {
                throw VideoEncodingError.validation("Decoded audio lacks usable sample timing.")
            }
            let (rawEnd, overflow) = clock.value.addingReportingOverflow(count)
            guard !overflow else { throw VideoEncodingError.resourceLimit("Decoded audio time exceeds the sample clock.") }
            let first = max(clock.value, clipStart.value, audibleStart.value)
            let last = min(rawEnd, clipEnd.value, audibleEnd.value)
            if clock >= clipEnd {
                reader.cancelReading()
                return nil
            }
            guard last > first else { continue }
            let writtenStart = first - clipStart.value
            let writtenEnd = writtenStart + (last - first)
            guard priorEnd.map({ $0 <= writtenStart }) ?? true else {
                throw VideoEncodingError.validation("Decoded audio sample intervals overlap.")
            }

            var slice: CMSampleBuffer?
            let copied = CMSampleBufferCopySampleBufferForRange(
                allocator: kCFAllocatorDefault, sampleBuffer: buffer,
                sampleRange: CFRange(location: Int(first - clock.value), length: Int(last - first)),
                sampleBufferOut: &slice
            )
            guard copied == noErr, let slice else {
                throw VideoEncodingError.read("Could not isolate the exact audio sample interval.")
            }
            var adjusted: CMSampleBuffer?
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: format.rate),
                presentationTimeStamp: CMTime(value: writtenStart, timescale: format.rate),
                decodeTimeStamp: .invalid
            )
            let adjustedStatus = CMSampleBufferCreateCopyWithNewTiming(
                allocator: kCFAllocatorDefault, sampleBuffer: slice, sampleTimingEntryCount: 1,
                sampleTimingArray: &timing, sampleBufferOut: &adjusted
            )
            guard adjustedStatus == noErr, let adjusted else {
                throw VideoEncodingError.read("Could not preserve the audio session clock.")
            }
            // The audible interval was selected once above. The new, already
            // sliced PCM buffer has no source codec priming/padding left to trim.
            CMRemoveAttachment(adjusted, key: kCMSampleBufferAttachmentKey_TrimDurationAtStart)
            CMRemoveAttachment(adjusted, key: kCMSampleBufferAttachmentKey_TrimDurationAtEnd)
            priorEnd = writtenEnd
            samplesAppended += last - first
            return adjusted
        }
        if reader.status == .failed { throw reader.error ?? VideoEncodingError.read("Source audio decode failed.") }
        return nil
    }
}

private final class VideoReader {
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    let sourceRange: CMTimeRange
    let sourceTimeScale: Int32
    let sourceDurations: [Int64: CMTime]
    let outputTimeScale: Int32
    let cfrStep: CMTime?
    private var sourceEnd: CMTime
    private var held: CMSampleBuffer?
    private var heldImage: CVPixelBuffer?
    private var nextPTS = CMTime.zero
    private(set) var emitted = [VideoEncodedSample]()

    init(asset: AVAsset, track: AVAssetTrack, timeScale: CMTimeScale, segments edits: [AVAssetTrackSegment],
         options: VideoEncodeOptions, isCancelled: () -> Bool) throws {
        sourceRange = options.range
        sourceEnd = options.range.start
        sourceTimeScale = timeScale
        sourceDurations = try Self.readDurations(track: track, edits: edits, range: options.range,
                                                scale: sourceTimeScale, isCancelled: isCancelled)
        switch options.timing {
        case .preserveSource:
            cfrStep = nil
            outputTimeScale = sourceTimeScale
        case let .cfrSampleHold(numerator, denominator):
            guard numerator > 0, denominator > 0, Int64(numerator) <= Int64(denominator) * Int64(VideoMedia.maximumFrameRate) else {
                throw VideoEncodingError.unsupported("A steady frame rate must be above 0 and at most \(VideoMedia.maximumFrameRate) fps.")
            }
            let factor = gcd(Int64(numerator), Int64(denominator))
            cfrStep = CMTime(value: Int64(denominator) / factor, timescale: Int32(Int64(numerator) / factor))
            outputTimeScale = Int32(Int64(numerator) / factor)
        }
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: options.sourcePixelFormat
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw VideoEncodingError.unsupported("Could not configure the source video decoder.") }
        reader.add(output)
        reader.timeRange = options.range
        guard reader.startReading() else { throw reader.error ?? VideoEncodingError.read("Video decoding could not start.") }
    }

    private static func readDurations(
        track: AVAssetTrack, edits: [AVAssetTrackSegment], range: CMTimeRange, scale: Int32, isCancelled: () -> Bool
    ) throws -> [Int64: CMTime] {
        // Decoder buffers may omit durations, and the compressed sample cursor
        // uses media time before the track edit. Apply the actual track mapping
        // rather than inferring an offset from the first decoded sample.
        guard !edits.isEmpty, edits.allSatisfy({ !$0.isEmpty && $0.timeMapping.source.duration == $0.timeMapping.target.duration }),
              let cursor = track.makeSampleCursorAtFirstSampleInDecodeOrder() else {
            throw VideoEncodingError.unsupported("The source lacks an exact, supported unit-rate video sample mapping.")
        }
        var durations = [Int64: CMTime]()
        var packetCount = 0
        repeat {
            try checkCancellation(isCancelled)
            packetCount += 1
            guard packetCount <= maximumSampleCount else {
                throw VideoEncodingError.resourceLimit("The source exceeds the presentation frame limit.")
            }
            let mediaPTS = cursor.presentationTimeStamp
            let duration = cursor.currentSampleDuration
            guard mediaPTS.isNumeric, duration.isNumeric, duration > .zero else {
                throw VideoEncodingError.unsupported("Source video has invalid compressed sample timing.")
            }
            for edit in edits {
                let mapping = edit.timeMapping
                if mediaPTS < mapping.source.start || mediaPTS >= mapping.source.end { continue }
                let pts = CMTimeAdd(mapping.target.start, CMTimeSubtract(mediaPTS, mapping.source.start))
                if pts < range.start || pts >= range.end { continue }
                let displayedDuration = min(duration, CMTimeSubtract(mapping.source.end, mediaPTS))
                let key = try exact(pts, on: scale).value
                guard displayedDuration > .zero, CMTimeAdd(pts, displayedDuration) <= range.end,
                      durations[key] == nil else {
                    throw VideoEncodingError.unsupported("The selected range must use exact, nonduplicate video frame boundaries.")
                }
                durations[key] = try exact(displayedDuration, on: scale)
            }
        } while cursor.stepInDecodeOrder(byCount: 1) == 1
        guard !durations.isEmpty else {
            throw VideoEncodingError.read("Source video did not yield timing intervals.")
        }
        return durations
    }

    private func sourceDuration(for pts: CMTime) throws -> CMTime {
        let key = try exact(pts, on: sourceTimeScale).value
        guard let duration = sourceDurations[key] else {
            throw VideoEncodingError.validation("A decoded frame has no matching container interval.")
        }
        return duration
    }

    private func nextSource() throws -> CMSampleBuffer? {
        guard let buffer = output.copyNextSampleBuffer() else {
            if reader.status == .failed { throw reader.error ?? VideoEncodingError.read("Source video decode failed.") }
            guard sourceEnd == sourceRange.end else {
                throw VideoEncodingError.validation("Decoded video does not cover the exact requested source range.")
            }
            return nil
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(buffer)
        let duration = try sourceDuration(for: pts)
        let end = CMTimeAdd(pts, duration)
        guard pts.isNumeric, duration.isNumeric, duration > .zero, end.isNumeric, pts == sourceEnd,
              end <= sourceRange.end, CMSampleBufferGetNumSamples(buffer) == 1 else {
            throw VideoEncodingError.unsupported("Video does not have contiguous exact presentation sample intervals.")
        }
        sourceEnd = end
        return buffer
    }

    func next(
        transform: (CMSampleBuffer) throws -> CVPixelBuffer,
        isCancelled: () -> Bool
    ) throws -> (CVPixelBuffer, VideoEncodedSample)? {
        try checkCancellation(isCancelled)
        guard emitted.count < maximumSampleCount || nextPTS >= sourceRange.duration else {
            throw VideoEncodingError.resourceLimit("The export exceeds the presentation frame limit.")
        }
        if let cfrStep {
            guard nextPTS < sourceRange.duration else {
                while try nextSource() != nil { try checkCancellation(isCancelled) }
                return nil
            }
            let sourceTime = CMTimeAdd(sourceRange.start, nextPTS)
            while held == nil || sourceTime >= sourceEnd {
                guard let next = try nextSource() else {
                    throw VideoEncodingError.validation("No source frame contains the CFR destination sample start.")
                }
                held = next
                heldImage = nil
                try checkCancellation(isCancelled)
            }
            if heldImage == nil, let held { heldImage = try transform(held) }
            guard let heldImage else { throw VideoEncodingError.read("A sampled CFR frame could not be rendered.") }
            let sample = VideoEncodedSample(pts: nextPTS, duration: cfrStep)
            nextPTS = CMTimeAdd(nextPTS, cfrStep)
            emitted.append(sample)
            return (heldImage, sample)
        }
        guard let source = try nextSource() else { return nil }
        let sourcePTS = CMSampleBufferGetPresentationTimeStamp(source)
        let duration = try sourceDuration(for: sourcePTS)
        let sample = VideoEncodedSample(
            pts: try exact(CMTimeSubtract(sourcePTS, sourceRange.start), on: outputTimeScale),
            duration: try exact(duration, on: outputTimeScale)
        )
        let image = try transform(source)
        nextPTS = CMTimeAdd(sample.pts, sample.duration)
        emitted.append(sample)
        return (image, sample)
    }

    var resultDuration: CMTime { nextPTS }
}

public enum VideoEncoder {
    /// Encode a validated source using a frozen rendering transform. Every emitted frame uses
    /// the transform's output in the preset's declared Rec.709 pixel format.
    public static func encode(
        source: URL,
        destination: URL,
        options: VideoEncodeOptions,
        transform: (CMSampleBuffer) throws -> CVPixelBuffer,
        isCancelled: @Sendable () -> Bool = { false }
    ) async throws -> VideoEncodingResult {
        let admission = try VideoDecodeAdmission.acquire(isCancelled: isCancelled)
        defer { withExtendedLifetime(admission) {} }

        try checkCancellation(isCancelled)
        try validate(options)
        guard source.isFileURL, destination.isFileURL,
              source.standardizedFileURL != destination.standardizedFileURL,
              !FileManager.default.fileExists(atPath: destination.path) else {
            throw VideoEncodingError.write("Choose a new output path separate from the original.")
        }
        let asset = VideoMedia.sourceAsset(source, preciseTiming: false)
        let videoTracks = try await loaded(or: []) { try await asset.loadTracks(withMediaType: .video) }
        guard videoTracks.count == 1, let videoTrack = videoTracks.first else {
            throw VideoEncodingError.unsupported("Export requires one validated source video stream.")
        }
        let sound = options.preserveAudio ? try await loaded(or: nil) { try await VideoMedia.audioTrack(asset) } : nil
        let timeScale = try await loaded(or: 0) { try await videoTrack.load(.naturalTimeScale) }
        let segments = try await loaded(or: []) { try await videoTrack.load(.segments) }

        let stage = destination.deletingLastPathComponent().appendingPathComponent(
            ".themegrade-export-\(UUID().uuidString.lowercased()).\(options.preset.fileExtension)"
        )
        defer { try? FileManager.default.removeItem(at: stage) }
        let audio = try sound.map {
            try AudioReader(asset: asset, track: $0.track, formats: $0.formats, range: options.range)
        }
        defer { audio?.reader.cancelReading() }
        let video = try VideoReader(asset: asset, track: videoTrack, timeScale: timeScale, segments: segments,
                                    options: options, isCancelled: isCancelled)
        defer { video.reader.cancelReading() }

        try write(to: stage, options: options, video: video, audio: audio, transform: transform,
                  isCancelled: isCancelled)

        try checkCancellation(isCancelled)
        let bitrate = try await validateEncoded(
            url: stage, options: options, expected: video.emitted, audio: audio, isCancelled: isCancelled
        )
        let hash = try sha256File(stage, isCancelled: isCancelled)
        try checkCancellation(isCancelled)
        guard renamex_np(stage.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw VideoEncodingError.write("Could not atomically publish the reserved video output.")
        }
        let audioInfo = audio.map {
            VideoEncodedAudio(sampleRate: $0.format.rate, channels: $0.format.channels, samplesAppended: $0.samplesAppended,
                              sourceCodec: $0.format.codec,
                              outputCodec: options.preset == .masterProRes422HQ ? kAudioFormatLinearPCM : kAudioFormatMPEG4AAC,
                              startRoundingDisplacement: $0.startDisplacement, endRoundingDisplacement: $0.endDisplacement)
        }
        return VideoEncodingResult(duration: video.resultDuration, samples: video.emitted, audio: audioInfo,
                                   averageBitrate: bitrate, outputSHA256: hash)
    }

    // The writer polls and blocks, so it stays synchronous.
    private static func write(
        to stage: URL, options: VideoEncodeOptions, video: VideoReader, audio: AudioReader?,
        transform: (CMSampleBuffer) throws -> CVPixelBuffer, isCancelled: () -> Bool
    ) throws {
        let writer = try AVAssetWriter(outputURL: stage, fileType: options.preset.fileType)
        writer.movieTimeScale = try commonTimeScale(video.outputTimeScale, audio?.format.rate)
        let videoSettings = videoSettings(options: options)
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw VideoEncodingError.unsupported("This device cannot encode the selected video preset.")
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        guard writer.canAdd(videoInput) else { throw VideoEncodingError.write("The writer rejected the video input.") }
        videoInput.mediaTimeScale = video.outputTimeScale
        videoInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)
        let audioInput: AVAssetWriterInput?
        if let audio {
            let audioSettings = audio.format.writerSettings(preset: options.preset)
            guard writer.canApply(outputSettings: audioSettings, forMediaType: .audio) else {
                throw VideoEncodingError.unsupported("This device cannot encode the selected source audio programme.")
            }
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            guard writer.canAdd(input) else { throw VideoEncodingError.write("The writer rejected the audio input.") }
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audioInput = input
        } else {
            audioInput = nil
        }

        guard writer.startWriting() else {
            throw writer.error ?? VideoEncodingError.write("The video writer could not start.")
        }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        var videoDone = false
        var audioDone = audio == nil
        var lastProgress = DispatchTime.now()
        while !videoDone || !audioDone {
            try checkCancellation(isCancelled)
            guard writer.status == .writing else {
                throw writer.error ?? VideoEncodingError.write("The video writer stopped before completion.")
            }
            var madeProgress = false
            if !videoDone, videoInput.isReadyForMoreMediaData {
                if let (image, sample) = try autoreleasepool(invoking: {
                    try video.next(transform: transform, isCancelled: isCancelled)
                }) {
                    let buffer = try makeVideoSample(image, sample: sample, options: options)
                    guard videoInput.append(buffer) else {
                        throw writer.error ?? VideoEncodingError.write("The writer rejected a rendered frame.")
                    }
                } else {
                    videoInput.markAsFinished()
                    videoDone = true
                }
                madeProgress = true
            }
            if let audio, let audioInput, !audioDone, audioInput.isReadyForMoreMediaData {
                if let sample = try autoreleasepool(invoking: { try audio.next(isCancelled: isCancelled) }) {
                    guard audioInput.append(sample) else {
                        throw writer.error ?? VideoEncodingError.write("The writer rejected a trimmed PCM sample block.")
                    }
                } else {
                    audioInput.markAsFinished()
                    audioDone = true
                }
                madeProgress = true
            }
            if madeProgress {
                lastProgress = .now()
            } else {
                guard DispatchTime.now() < lastProgress + .seconds(30) else {
                    throw VideoEncodingError.write("Encoder made no progress within 30 seconds.")
                }
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
        if let audio, audio.samplesAppended == 0 {
            throw VideoEncodingError.validation("The selected range contains no preserved source audio samples.")
        }
        guard !video.emitted.isEmpty else { throw VideoEncodingError.validation("No frames were encoded.") }
        writer.endSession(atSourceTime: video.resultDuration)
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        let finishLimit = DispatchTime.now() + .seconds(30)
        while finished.wait(timeout: .now() + .milliseconds(20)) == .timedOut {
            try checkCancellation(isCancelled)
            guard DispatchTime.now() < finishLimit else {
                throw VideoEncodingError.write("The encoder did not finish within 30 seconds.")
            }
        }
        guard writer.status == .completed else { throw writer.error ?? VideoEncodingError.write("Encoding did not complete.") }
    }

    private static func validate(_ options: VideoEncodeOptions) throws {
        let width = options.width
        let height = options.height
        let landscape = width <= 4096 && height <= 2160
        let portrait = width <= 2160 && height <= 4096
        guard width >= 2, height >= 2, width % 2 == 0, height % 2 == 0, landscape || portrait else {
            throw VideoEncodingError.unsupported("The preset requires supported even output dimensions.")
        }
        guard options.contentWidth > 0, options.contentHeight > 0,
              [width, width - 1].contains(options.contentWidth),
              [height, height - 1].contains(options.contentHeight),
              options.preset.isDelivery || (options.contentWidth == width && options.contentHeight == height) else {
            throw VideoEncodingError.unsupported("Output content dimensions do not match the supported aperture and padding policy.")
        }
        let rate = Int64(options.expectedFrameRateNumerator)
        let divisor = Int64(options.expectedFrameRateDenominator)
        guard rate > 0, divisor > 0, rate <= divisor * Int64(VideoMedia.maximumFrameRate) else {
            throw VideoEncodingError.unsupported("The frame rate must be above 0 and at most \(VideoMedia.maximumFrameRate) fps.")
        }
        guard options.range.start.isNumeric, options.range.end.isNumeric, options.range.duration.isNumeric,
              options.range.duration > .zero, options.range.duration <= CMTime(value: 1800, timescale: 1) else {
            throw VideoEncodingError.unsupported("Export requires a positive supported exact source range.")
        }
    }

    private static func videoSettings(options: VideoEncodeOptions) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoCodecKey: options.preset.codec,
            AVVideoWidthKey: options.width,
            AVVideoHeightKey: options.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ]
        if options.contentWidth != options.width || options.contentHeight != options.height {
            settings[AVVideoCleanApertureKey] = [
                AVVideoCleanApertureWidthKey: options.contentWidth, AVVideoCleanApertureHeightKey: options.contentHeight,
                AVVideoCleanApertureHorizontalOffsetKey: Double(options.contentWidth - options.width) / 2,
                AVVideoCleanApertureVerticalOffsetKey: Double(options.contentHeight - options.height) / 2
            ]
        }
        let fps = Double(options.expectedFrameRateNumerator) / Double(options.expectedFrameRateDenominator)
        if let bitRate = options.preset.averageBitRate(width: options.width, height: options.height, fps: fps) {
            settings[AVVideoCompressionPropertiesKey] = [
                AVVideoProfileLevelKey: options.preset == .reviewHEVC
                    ? kVTProfileLevel_HEVC_Main10_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel,
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: Int(ceil(2 * fps)),
                AVVideoAllowFrameReorderingKey: false
            ]
        }
        return settings
    }

    private static func makeVideoSample(
        _ image: CVPixelBuffer, sample: VideoEncodedSample, options: VideoEncodeOptions
    ) throws -> CMSampleBuffer {
        guard CVPixelBufferGetWidth(image) == options.width, CVPixelBufferGetHeight(image) == options.height,
              CVPixelBufferGetPixelFormatType(image) == options.preset.outputPixelFormat else {
            throw VideoEncodingError.validation("Rendered frame differs from the preset's frozen pixel format or dimensions.")
        }
        CVBufferSetAttachment(image, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(image, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(image, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        var description: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image,
                                                          formatDescriptionOut: &description) == noErr,
              let description else {
            throw VideoEncodingError.write("Could not create the native rendered frame format.")
        }
        var timing = CMSampleTimingInfo(duration: sample.duration, presentationTimeStamp: sample.pts,
                                        decodeTimeStamp: .invalid)
        var buffer: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image,
                                                       formatDescription: description, sampleTiming: &timing,
                                                       sampleBufferOut: &buffer) == noErr, let buffer else {
            throw VideoEncodingError.write("Could not attach the exact presentation interval to a rendered frame.")
        }
        return buffer
    }

    private static func validateEncoded(
        url: URL, options: VideoEncodeOptions, expected: [VideoEncodedSample], audio: AudioReader?,
        isCancelled: () -> Bool
    ) async throws -> Double? {
        let asset = AVURLAsset(url: url)
        let videoTracks = try await loaded(or: []) { try await asset.loadTracks(withMediaType: .video) }
        guard videoTracks.count == 1, let video = videoTracks.first,
              let description = (try await loaded(or: []) { try await video.load(.formatDescriptions) }).first else {
            throw VideoEncodingError.validation("Reopened export has no valid video programme.")
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(description)
        let metadata = CMFormatDescriptionGetExtensions(description) as NSDictionary?
        guard CMFormatDescriptionGetMediaSubType(description) == options.preset.codecFourCC,
              dimensions.width == options.width, dimensions.height == options.height,
              metadata?[kCMFormatDescriptionExtension_ColorPrimaries] as? String == AVVideoColorPrimaries_ITU_R_709_2,
              metadata?[kCMFormatDescriptionExtension_TransferFunction] as? String == AVVideoTransferFunction_ITU_R_709_2,
              metadata?[kCMFormatDescriptionExtension_YCbCrMatrix] as? String == AVVideoYCbCrMatrix_ITU_R_709_2 else {
            throw VideoEncodingError.validation("Reopened video format, dimensions, or SDR colour tags differ from the export preset.")
        }
        let reader = try AVAssetReader(asset: asset)
        let videoOutput = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        guard reader.canAdd(videoOutput) else { throw VideoEncodingError.validation("Could not validate output video timing.") }
        reader.add(videoOutput)
        guard reader.startReading() else { throw reader.error ?? VideoEncodingError.validation("Output video could not reopen.") }
        var position = 0
        while let sample = videoOutput.copyNextSampleBuffer() {
            try checkCancellation(isCancelled)
            if CMSampleBufferGetNumSamples(sample) == 0 { continue }
            guard position < expected.count,
                  CMSampleBufferGetPresentationTimeStamp(sample) == expected[position].pts,
                  CMSampleBufferGetDuration(sample) == expected[position].duration else {
                throw VideoEncodingError.validation("Reopened video presentation intervals differ from the frozen encoder schedule.")
            }
            position += 1
        }
        guard reader.status == .completed, position == expected.count else {
            throw VideoEncodingError.validation("Reopened video frame count differs from the encoder schedule.")
        }
        try validateDecodedFrames(asset: asset, track: video, expected: expected,
                                  format: options.preset.outputPixelFormat, isCancelled: isCancelled)
        let program = try await loaded(or: []) { try await asset.loadTracks(withMediaType: .audio) }
        if let audio {
            guard program.count == 1, let track = program.first,
                  let audioDescription = (try await loaded(or: []) { try await track.load(.formatDescriptions) }).first else {
                throw VideoEncodingError.validation("Reopened export lost the selected audio programme.")
            }
            let codec = options.preset == .masterProRes422HQ ? kAudioFormatLinearPCM : kAudioFormatMPEG4AAC
            guard let stream = CMAudioFormatDescriptionGetStreamBasicDescription(audioDescription)?.pointee,
                  stream.mFormatID == codec, stream.mSampleRate == Double(audio.format.rate),
                  stream.mChannelsPerFrame == audio.format.channels,
                  options.preset != .masterProRes422HQ || stream.mBitsPerChannel == 24 else {
                throw VideoEncodingError.validation("Reopened audio codec, rate, channels, or precision changed.")
            }
        } else if !program.isEmpty {
            throw VideoEncodingError.validation("Reopened export contains audio despite the selected audio policy.")
        }
        let value = Double(try await loaded(or: 0) { try await video.load(.estimatedDataRate) })
        return value.isFinite && value > 0 ? value : nil
    }

    private static func validateDecodedFrames(
        asset: AVAsset, track: AVAssetTrack, expected: [VideoEncodedSample], format: OSType,
        isCancelled: () -> Bool
    ) throws {
        let indices = Set([0, expected.count / 2, expected.count - 1]).sorted()
        for index in indices {
            try checkCancellation(isCancelled)
            let boundary = expected[index]
            let decoder = try AVAssetReader(asset: asset)
            defer { decoder.cancelReading() }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: format
            ])
            output.alwaysCopiesSampleData = false
            guard decoder.canAdd(output) else { throw VideoEncodingError.validation("Could not validate decoded export frames.") }
            decoder.add(output)
            decoder.timeRange = CMTimeRange(start: boundary.pts, duration: boundary.duration)
            guard decoder.startReading() else {
                throw decoder.error ?? VideoEncodingError.validation("Decoded export frame could not reopen.")
            }
            guard let buffer = output.copyNextSampleBuffer(),
                  CMSampleBufferGetPresentationTimeStamp(buffer) == boundary.pts,
                  CMSampleBufferGetImageBuffer(buffer) != nil else {
                throw VideoEncodingError.validation("A selected reopened frame could not decode at the expected PTS.")
            }
        }
    }

    private static func sha256File(_ url: URL, isCancelled: () -> Bool) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 1024 * 1024), !block.isEmpty {
            try checkCancellation(isCancelled)
            hash.update(data: block)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
