import AVFoundation
import AudioToolbox
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import os
import ThemeGradeContracts

public enum VideoMediaError: LocalizedError {
    case unsupported(String)
    case read(String)
    case sourceChanged

    public var errorDescription: String? {
        switch self {
        case let .unsupported(message), let .read(message): message
        case .sourceChanged: "The video source changed or is unavailable. Relink it to a file matching the original."
        }
    }
}

public struct VideoFrameSample: Codable, Equatable, Sendable {
    public let sampleIndex: Int
    public let pts: RationalTime
    public let duration: RationalTime
    public let decodeSampleReference: Int
    public let isSyncSample: Bool

    public var time: CMTime { CMTime(value: pts.ticks, timescale: pts.timescale) }
    public var length: CMTime { CMTime(value: duration.ticks, timescale: duration.timescale) }

    enum CodingKeys: String, CodingKey {
        case sampleIndex = "sample_index", pts, duration
        case decodeSampleReference = "decode_sample_reference", isSyncSample = "is_sync_sample"
    }
}

public struct VideoFrameIndex: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let samples: [VideoFrameSample]

    public init(samples: [VideoFrameSample]) { self.schemaVersion = "1.0.0"; self.samples = samples }

    public var isVariableFrameRate: Bool {
        guard let first = samples.first else { return false }
        return samples.dropFirst().contains { $0.duration != first.duration }
    }

    public var coverage: CMTimeRange {
        guard let first = samples.first, let last = samples.last else { return .invalid }
        return CMTimeRange(start: first.time, end: CMTimeAdd(last.time, last.length))
    }

    public func containing(_ time: CMTime) -> VideoFrameSample? {
        guard coverage.containsTime(time) else { return nil }
        var low = 0
        var high = samples.count
        while low < high {
            let mid = low + (high - low) / 2
            if CMTimeCompare(samples[mid].time, time) <= 0 { low = mid + 1 }
            else { high = mid }
        }
        guard low > 0 else { return nil }
        let sample = samples[low - 1]
        return CMTimeCompare(time, CMTimeAdd(sample.time, sample.length)) < 0 ? sample : nil
    }

    enum CodingKeys: String, CodingKey { case schemaVersion = "schema_version"; case samples }
}

public struct VideoAudioInfo: Sendable {
    public let sampleRate: Int
    public let channels: Int
    public let supported: Bool
    /// The file has more channels, or an unusual rate or codec, so an export mixes it to 48 kHz stereo.
    public var mixed = false
}

public struct VideoSource: Sendable {
    public let url: URL
    public let sha256: String
    public let byteLength: Int64
    public let width: Int
    public let height: Int
    public let orientation: Int
    public let codec: String
    public let bitDepth: Int
    public let fullRange: Bool
    public let nominalRate: Double
    public let frameIndex: VideoFrameIndex
    public let audio: VideoAudioInfo?
    /// What the file says about its colours.
    public let recognition: VideoColorRecognition
    /// The format its colours are restored from. It starts as the recognised one, and the person can choose another.
    public private(set) var colorFormat: VideoColorFormat
    fileprivate let halvesChromaRows: Bool
    fileprivate let inspectedFileVersion: VideoFileVersion?

    /// The same clip, with its colours read as another format.
    public func reading(as format: VideoColorFormat) -> VideoSource {
        var copy = self
        copy.colorFormat = format
        return copy
    }

    public var decoderPixelFormat: OSType {
        if bitDepth >= 10, halvesChromaRows {
            return fullRange ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        }
        if bitDepth >= 10 {
            return fullRange ? kCVPixelFormatType_422YpCbCr10BiPlanarFullRange : kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        }
        return fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    }
    public var orientedWidth: Int { orientation >= 5 ? height : width }
    public var orientedHeight: Int { orientation >= 5 ? width : height }
}

public struct VideoSourceVersion: Sendable {
    fileprivate let url: URL
    fileprivate let file: VideoFileVersion
    public let matchesInspection: Bool

    public func checkCurrent() throws {
        guard file == VideoFileVersion(url) else { throw VideoMediaError.sourceChanged }
    }

    fileprivate func fingerprint() throws -> String {
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        }
        guard descriptor >= 0 else { throw VideoMediaError.sourceChanged }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        defer { try? handle.close() }
        guard file == VideoFileVersion(descriptor: descriptor) else { throw VideoMediaError.sourceChanged }
        let identity = try VideoMedia.sourceIdentity(handle)
        guard identity.length == file.byteLength, file == VideoFileVersion(descriptor: descriptor) else {
            throw VideoMediaError.sourceChanged
        }
        try checkCurrent()
        return identity.digest
    }
}

/// Bind viewport input to the inspected bytes. Keep one stable fallback fingerprint, including a mismatch.
public struct VideoPreviewSourceVerifier: Sendable {
    private var lastFingerprint: (url: URL, file: VideoFileVersion, digest: String)?

    public init() {}

    public mutating func verify(_ source: VideoSource) throws -> VideoSourceVersion {
        guard let inspected = source.inspectedFileVersion,
              let current = VideoFileVersion(source.url), current.byteLength == source.byteLength else {
            throw VideoMediaError.sourceChanged
        }
        let version = VideoSourceVersion(url: source.url, file: current, matchesInspection: current == inspected)
        if version.matchesInspection { return version }

        let digest: String
        if let lastFingerprint, lastFingerprint.url == source.url, lastFingerprint.file == current {
            digest = lastFingerprint.digest
        } else {
            digest = try version.fingerprint()
            lastFingerprint = (source.url, current, digest)
        }
        guard digest == source.sha256 else { throw VideoMediaError.sourceChanged }
        return version
    }
}

fileprivate struct VideoFileVersion: Equatable, Sendable {
    private let device: dev_t
    private let inode: ino_t
    let byteLength: off_t
    private let modifiedSeconds: Int
    private let modifiedNanoseconds: Int
    private let changedSeconds: Int
    private let changedNanoseconds: Int

    init?(_ url: URL) {
        var info = stat()
        let status = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return fstatat(AT_FDCWD, path, &info, 0)
        }
        guard status == 0 else { return nil }
        self.init(info)
    }

    init?(descriptor: Int32) {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return nil }
        self.init(info)
    }

    private init?(_ info: stat) {
        guard (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        device = info.st_dev
        inode = info.st_ino
        byteLength = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }
}

public extension RationalTime {
    init(_ value: CMTime) throws {
        guard value.isNumeric, value.epoch == 0, !value.flags.contains(.hasBeenRounded) else {
            throw VideoMediaError.unsupported("The source contains an unrepresentable media timestamp.")
        }
        try self.init(ticks: value.value, timescale: value.timescale)
    }
}

public enum VideoMedia {
    /// The managed object store addresses already-admitted MOV/MP4 files by content digest.
    public static func sourceAsset(_ url: URL, preciseTiming: Bool = true) -> AVURLAsset {
        var options: [String: Any] = [
            AVURLAssetPreferPreciseDurationAndTimingKey: preciseTiming,
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ]
        if url.isFileURL, url.pathExtension.isEmpty, ContentDigest.isValid(url.lastPathComponent) {
            options[AVURLAssetOverrideMIMETypeKey] = "video/quicktime"
        }
        return AVURLAsset(url: url, options: options)
    }

    public static func inspect(_ url: URL, expectedManagedDigest: String? = nil,
                               checkingCodec: (@Sendable (String) throws -> Void)? = nil) async throws -> VideoSource {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fileExtension = url.pathExtension.lowercased()
        let isManagedOriginal = fileExtension.isEmpty && expectedManagedDigest == url.lastPathComponent &&
            ContentDigest.isValid(url.lastPathComponent)
        guard ["mov", "mp4", "m4v"].contains(fileExtension) || isManagedOriginal else {
            throw VideoMediaError.unsupported("ThemeGrade opens MOV, MP4 and M4V videos. Convert this one first.")
        }
        let fileVersion = VideoFileVersion(url)
        let managedIdentity = try isManagedOriginal ? sourceIdentity(url) : nil
        if let managedIdentity, managedIdentity.digest != expectedManagedDigest {
            throw VideoMediaError.read("The managed video does not match its saved source digest.")
        }
        let asset = sourceAsset(url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard tracks.count == 1, let track = tracks.first else {
            throw VideoMediaError.unsupported("Use a video with one picture track.")
        }
        let descriptions = try await track.load(.formatDescriptions)
        guard descriptions.count == 1, let format = descriptions.first else {
            throw VideoMediaError.unsupported("Multiple picture formats in one video are unsupported.")
        }
        let (codec, depth, halvesChromaRows) = try codecDetails(format)
        try validateGeometry(format)
        try checkingCodec?(codec)
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        let w = Int(dimensions.width), h = Int(dimensions.height)
        let rate = Double(try await track.load(.nominalFrameRate))
        let orientation = try await displayOrientation(track.load(.preferredTransform))
        let wide = max(w, h)
        let narrow = min(w, h)
        guard (1...4096).contains(wide), (1...2160).contains(narrow) else {
            throw VideoMediaError.unsupported("This video is \(w) × \(h). The largest supported size is 4096 × 2160.")
        }
        guard rate > 0, rate <= Double(maximumFrameRate) + 0.1 else {
            throw VideoMediaError.unsupported("Videos can have at most \(maximumFrameRate) frames a second.")
        }
        guard CMTimeCompare(try await asset.load(.duration), CMTime(value: 1800, timescale: 1)) <= 0 else {
            throw VideoMediaError.unsupported("Videos can be at most 30 minutes long.")
        }
        let mappings = try await track.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping)
        guard !mappings.isEmpty, mappings.allSatisfy({ $0.source.duration == $0.target.duration }) else {
            throw VideoMediaError.unsupported("Only exact 1× source edit mappings are supported.")
        }
        let extensions = CMFormatDescriptionGetExtensions(format) as? [String: Any]
        let fullRange = extensions?[kCMFormatDescriptionExtension_FullRangeVideo as String] as? Bool ?? false
        let notes = cameraNotes(url)
        let recognition = try await recognise(format, width: w, height: h, notes: notes, maker: cameraMaker(asset, notes: notes))
        let index = try await indexReader.read(asset, track: track, mappings: mappings)
        try Task.checkCancellation()
        let audio = try await audioInfo(asset)
        let identity = try sourceIdentity(url)
        if let managedIdentity, managedIdentity.digest != identity.digest || managedIdentity.length != identity.length {
            throw VideoMediaError.read("The managed video changed during native inspection.")
        }
        return VideoSource(url: url, sha256: identity.digest, byteLength: identity.length, width: w, height: h,
                           orientation: orientation, codec: codec, bitDepth: depth, fullRange: fullRange, nominalRate: rate,
                           frameIndex: index, audio: audio, recognition: recognition, colorFormat: recognition.format,
                           halvesChromaRows: halvesChromaRows,
                           inspectedFileVersion: fileVersion == VideoFileVersion(url) ? fileVersion : nil)
    }

    public static let maximumFrameRate = 240

    /// The codec, the bits of each colour, and whether colour is stored for every second row only.
    private static func codecDetails(_ format: CMFormatDescription) throws -> (codec: String, depth: Int, halvesChromaRows: Bool) {
        let atoms = CMFormatDescriptionGetExtension(format,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any] ?? [:]
        func atom(_ name: String) -> [UInt8]? { (atoms[name] as? Data).map { [UInt8]($0) } }
        switch CMFormatDescriptionGetMediaSubType(format) {
        case kCMVideoCodecType_H264:
            // Profiles above High can hold 10 bits; 122 and 244 also keep colour for every row.
            let profile = atom("avcC").flatMap { $0.count > 1 ? $0[1] : nil } ?? 100
            if profile == 244 { throw VideoMediaError.unsupported("This kind of H.264 (4:4:4) can’t be read on a Mac. Convert it to ProRes first.") }
            return ("h264", [110, 122].contains(profile) ? 10 : 8, profile != 122)
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_DolbyVisionHEVC:
            if let dolby = atom("dvcC") ?? atom("dvvC"), dolby.count > 2, dolby[2] >> 1 == 5 {
                throw VideoMediaError.unsupported("This kind of Dolby Vision (profile 5) can’t be read as ordinary video.")
            }
            guard let record = atom("hvcC"), record.count > 18 else {
                throw VideoMediaError.unsupported("This HEVC video doesn’t describe itself fully.")
            }
            let chroma = record[16] & 3, depth = Int(record[17] & 7) + 8
            guard depth <= 12 else { throw VideoMediaError.unsupported("This HEVC video has more than 12 bits of colour.") }
            return ("hevc", depth, chroma <= 1)
        case kCMVideoCodecType_AppleProRes422Proxy: return ("prores422proxy", 10, false)
        case kCMVideoCodecType_AppleProRes422LT: return ("prores422lt", 10, false)
        case kCMVideoCodecType_AppleProRes422: return ("prores422", 10, false)
        case kCMVideoCodecType_AppleProRes422HQ: return ("prores422hq", 10, false)
        case kCMVideoCodecType_AppleProRes4444: return ("prores4444", 12, false)
        case kCMVideoCodecType_AppleProRes4444XQ: return ("prores4444xq", 12, false)
        case kCMVideoCodecType_AppleProResRAW, kCMVideoCodecType_AppleProResRAWHQ:
            throw VideoMediaError.unsupported("ProRes RAW isn’t supported. Export it as ProRes 422 HQ in the camera’s log format first.")
        case let other:
            let code = String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: other >> $0) }, as: UTF8.self)
            let names = ["av01": "AV1", "vp09": "VP9", "jpeg": "Motion JPEG", "mjpa": "Motion JPEG", "mp4v": "MPEG-4 Part 2",
                         "AVdn": "DNxHD", "AVdh": "DNxHR", "CFHD": "CineForm"]
            throw VideoMediaError.unsupported("ThemeGrade reads H.264, HEVC and ProRes video. This one uses \(names[code] ?? code), so convert it first.")
        }
    }

    private static func validateGeometry(_ format: CMFormatDescription) throws {
        let values = CMFormatDescriptionGetExtensions(format) as? [String: Any] ?? [:]
        if let fields = values[kCMFormatDescriptionExtension_FieldCount as String] as? Int, fields != 1 {
            throw VideoMediaError.unsupported("Interlaced video isn’t supported.")
        }
        if let spacing = values[kCMFormatDescriptionExtension_PixelAspectRatio as String] as? [String: Int],
           spacing["HorizontalSpacing"] != spacing["VerticalSpacing"] {
            throw VideoMediaError.unsupported("This video has stretched (non-square) pixels, which aren’t supported.")
        }
    }

    /// The sound the app keeps. Newer phones record a second, spatial track beside the normal one, so the first
    /// playing track that can be read is used. Other layouts and rates are mixed to 48 kHz stereo on export.
    static func audioTrack(_ asset: AVAsset) async throws -> (track: AVAssetTrack, formats: [CMFormatDescription])? {
        var fallback: (AVAssetTrack, [CMFormatDescription])?
        for track in try await asset.loadTracks(withMediaType: .audio) {
            let (formats, enabled, playable) = try await track.load(.formatDescriptions, .isEnabled, .isDecodable)
            guard playable, !formats.isEmpty else { continue }
            if enabled, AudioFormat.isPlain(formats) { return (track, formats) }
            if fallback == nil { fallback = (track, formats) }
        }
        return fallback
    }

    private static func audioInfo(_ asset: AVAsset) async throws -> VideoAudioInfo? {
        guard let (_, formats) = try await audioTrack(asset) else {
            return try await asset.loadTracks(withMediaType: .audio).isEmpty ? nil
                : VideoAudioInfo(sampleRate: 0, channels: 0, supported: false)
        }
        guard let format = try? AudioFormat(formats: formats) else { return VideoAudioInfo(sampleRate: 0, channels: 0, supported: false) }
        return VideoAudioInfo(sampleRate: Int(format.rate), channels: Int(format.channels), supported: true, mixed: format.isConverted)
    }

    private static func displayOrientation(_ transform: CGAffineTransform) throws -> Int {
        let coefficients = [transform.a, transform.b, transform.c, transform.d]
        let integers = coefficients.map { Int($0.rounded()) }
        guard zip(coefficients, integers).allSatisfy({ abs($0 - CGFloat($1)) <= 1e-6 }) else {
            throw VideoMediaError.unsupported("The video display transform is not an orientation.")
        }
        switch integers {
        case [1, 0, 0, 1]: return 1
        case [-1, 0, 0, 1]: return 2
        case [-1, 0, 0, -1]: return 3
        case [1, 0, 0, -1]: return 4
        case [0, 1, 1, 0]: return 5
        case [0, 1, -1, 0]: return 6
        case [0, -1, -1, 0]: return 7
        case [0, -1, 1, 0]: return 8
        default: throw VideoMediaError.unsupported("The video display transform is not supported.")
        }
    }

    // AVAssetReader's packet pull blocks while Core Media supplies the next
    // buffer. Keep concurrent probes from exhausting Swift's cooperative pool.
    // A serial executor preserves task cancellation during long packet scans.
    private static let indexReader = IndexReader()

    private actor IndexReader {
        private let queue = DispatchSerialQueue(label: "ThemeGrade.video-index", qos: .userInitiated)
        nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

        func read(_ asset: AVURLAsset, track: AVAssetTrack, mappings: [CMTimeMapping]) throws -> VideoFrameIndex {
            try Task.checkCancellation()
            return try VideoMedia.buildIndex(asset, track: track, mappings: mappings)
        }
    }

    private static func buildIndex(_ asset: AVURLAsset, track: AVAssetTrack, mappings: [CMTimeMapping]) throws -> VideoFrameIndex {
        let reader = try AVAssetReader(asset: asset)
        let packets = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        packets.alwaysCopiesSampleData = false
        guard reader.canAdd(packets) else { throw VideoMediaError.read("The video reader cannot open the selected track.") }
        reader.add(packets)
        guard reader.startReading() else { throw reader.error ?? VideoMediaError.read("Unable to read video samples.") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        struct Packet {
            let timing: CMSampleTimingInfo
            let decodeIndex: Int
            let sync: Bool
        }
        var indexed: [Packet] = []
        while let buffer = packets.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard CMSampleBufferGetNumSamples(buffer) > 0 else { continue }
            let information = try buffer.sampleTimingInfos()
            let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[String: Any]]
            for (i, sample) in information.enumerated() {
                let flags = attachments.flatMap { $0.indices.contains(i) ? $0[i] : nil }
                let sync = (flags?[kCMSampleAttachmentKey_NotSync as String] as? Bool) != true
                indexed.append(Packet(timing: sample, decodeIndex: indexed.count, sync: sync))
            }
            guard indexed.count <= 110_000 else { throw VideoMediaError.unsupported("Too many video presentation samples.") }
        }
        guard reader.status == .completed, !indexed.isEmpty else {
            throw reader.error ?? VideoMediaError.read("No usable video presentation samples.")
        }
        let presentation = indexed.flatMap { packet in
            let pts = packet.timing.presentationTimeStamp
            return mappings.compactMap { mapping -> Packet? in
                guard mapping.source.containsTime(pts) else { return nil }
                var timing = packet.timing
                timing.presentationTimeStamp = mapping.target.start + (pts - mapping.source.start)
                return Packet(timing: timing, decodeIndex: packet.decodeIndex, sync: packet.sync)
            }
        }.sorted { $0.timing.presentationTimeStamp < $1.timing.presentationTimeStamp }
        guard !presentation.isEmpty else {
            throw VideoMediaError.unsupported("The track has no frames in its presentation edit range.")
        }
        var result: [VideoFrameSample] = []
        var end: CMTime?
        for (i, packet) in presentation.enumerated() {
            let pts = packet.timing.presentationTimeStamp
            var duration = packet.timing.duration
            if !duration.isNumeric || duration <= .zero, i + 1 < presentation.count {
                duration = CMTimeSubtract(presentation[i + 1].timing.presentationTimeStamp, pts)
            }
            guard duration.isNumeric, duration > .zero, end.map({ $0 == pts }) ?? true else {
                throw VideoMediaError.unsupported("The clip has missing, overlapping or non-contiguous presentation intervals.")
            }
            end = CMTimeAdd(pts, duration)
            result.append(try VideoFrameSample(sampleIndex: i, pts: RationalTime(pts), duration: RationalTime(duration),
                                               decodeSampleReference: packet.decodeIndex, isSyncSample: packet.sync))
        }
        return VideoFrameIndex(samples: result)
    }

    public static func sourceIdentity(_ url: URL) throws -> (digest: String, length: Int64) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try sourceIdentity(handle)
    }

    fileprivate static func sourceIdentity(_ handle: FileHandle) throws -> (digest: String, length: Int64) {
        var sha = SHA256()
        var length: Int64 = 0
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            sha.update(data: chunk)
            length += Int64(chunk.count)
        }
        return (sha.finalize().map { String(format: "%02x", $0) }.joined(), length)
    }

    public static func openFrameSource(_ source: VideoSource, startingAt time: CMTime? = nil,
                                       endingAt end: CMTime? = nil) async throws -> sending VideoFrameSource {
        let asset = sourceAsset(source.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoMediaError.read("No video track is available.")
        }
        let admission = try await VideoDecodeAdmission.acquireReader()
        try Task.checkCancellation()
        return try VideoFrameSource(asset: asset, track: track, source: source, startingAt: time, endingAt: end,
                                    admission: admission)
    }

    public static func preview(_ rgba: [Float], source: VideoSource, maxEdge: Int = 1280,
                               profile: ColorProfile = .rec709) -> StillImage {
        StillImage(width: source.orientedWidth, height: source.orientedHeight, orientation: source.orientation,
                   sourceDigest: source.sha256, profileWasDeclared: false, rgba: rgba)
            .preview(maxEdge: maxEdge, profile: profile)
    }

    public static func trackingPreview(_ rgba: [Float], source: VideoSource, width: Int, height: Int) throws -> StillImage {
        guard (1...source.orientedWidth).contains(width), (1...source.orientedHeight).contains(height),
              max(width, height) <= 512, rgba.count == source.orientedWidth * source.orientedHeight * 4 else {
            throw VideoMediaError.read("The decoded frame does not match the tracking raster geometry.")
        }
        return try StillImage(width: source.orientedWidth, height: source.orientedHeight, orientation: source.orientation,
                              sourceDigest: source.sha256, profileWasDeclared: false, rgba: rgba)
            .resizedPreview(width: width, height: height, profile: .rec709, checkCancellation: { try Task.checkCancellation() })
    }

    /// A frame as normal Rec.709 video, with its original colours restored.
    public static func decode(_ buffer: CVPixelBuffer, source: VideoSource) throws -> [Float] {
        try decode(buffer, orientation: source.orientation, matrix: source.recognition.matrix,
                   conversion: conversion(for: source))
    }

    /// The tables for a format are the same for every frame, so they are made once.
    static func conversion(for source: VideoSource) -> VideoColorConversion? {
        guard source.colorFormat != .rec709 else { return nil }
        let key = ConversionKey(format: source.colorFormat, fullRange: source.fullRange)
        return conversions.withLock { saved in
            if let ready = saved[key] { return ready }
            let made = VideoColorConversion(key.format, fullRange: key.fullRange)
            saved[key] = made
            return made
        }
    }

    private struct ConversionKey: Hashable { let format: VideoColorFormat; let fullRange: Bool }
    private static let conversions = OSAllocatedUnfairLock(initialState: [ConversionKey: VideoColorConversion]())

    public static func decode(_ buffer: CVPixelBuffer, orientation: Int = 1, matrix: VideoMatrix = .rec709,
                              conversion: VideoColorConversion? = nil) throws -> [Float] {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        let high: Bool
        let full: Bool
        let verticalFactor: Int
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: high = false; full = false; verticalFactor = 2
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: high = false; full = true; verticalFactor = 2
        case kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange: high = true; full = false; verticalFactor = 1
        case kCVPixelFormatType_422YpCbCr10BiPlanarFullRange: high = true; full = true; verticalFactor = 1
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange: high = true; full = false; verticalFactor = 2
        case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange: high = true; full = true; verticalFactor = 2
        default: throw VideoMediaError.unsupported("The decoder did not provide a supported YCbCr buffer.")
        }
        guard CVPixelBufferGetPlaneCount(buffer) == 2, (1...8).contains(orientation),
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else {
            throw VideoMediaError.read("Unable to access the decoded YCbCr planes.")
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let yPlane = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else {
            throw VideoMediaError.read("The decoder returned missing planes.")
        }
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let outWidth = orientation >= 5 ? height : width
        let outHeight = orientation >= 5 ? width : height
        let chromaWidth = CVPixelBufferGetWidthOfPlane(buffer, 1)
        let chromaHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let location = CVBufferCopyAttachment(buffer, kCVImageBufferChromaLocationTopFieldKey, nil) as? String
        if location == kCVImageBufferChromaLocation_DV420 as String {
            throw VideoMediaError.unsupported("DV-specific chroma siting is unsupported.")
        }
        let centered = [kCVImageBufferChromaLocation_Center as String,
                        kCVImageBufferChromaLocation_Top as String,
                        kCVImageBufferChromaLocation_Bottom as String]
        let originX = location.map(centered.contains) == true ? 0.5 : 0.0
        let top = [kCVImageBufferChromaLocation_TopLeft as String, kCVImageBufferChromaLocation_Top as String]
        let bottom = [kCVImageBufferChromaLocation_BottomLeft as String, kCVImageBufferChromaLocation_Bottom as String]
        let originY: Double
        if verticalFactor == 1 || location.map(top.contains) == true { originY = 0 }
        else if location.map(bottom.contains) == true { originY = 1 }
        else { originY = 0.5 }
        func chromaAxis(count: Int, chromaCount: Int, origin: Double, factor: Double)
            -> [ChromaInterpolation] {
            (0..<count).map { position in
                let coordinate = max(0, min(Double(chromaCount - 1), (Double(position) - origin) / factor))
                let lower = Int(coordinate)
                return (lower, min(lower + 1, chromaCount - 1), coordinate - Double(lower))
            }
        }
        let horizontal = chromaAxis(count: width, chromaCount: chromaWidth, origin: originX, factor: 2)
        let vertical = chromaAxis(count: height, chromaCount: chromaHeight, origin: originY,
                                  factor: Double(verticalFactor))

        let count = outWidth * outHeight * 4
        let step = high ? 4.0 : 1.0
        let fullRangeDivisor = high ? 1023.0 : 255.0
        return try [Float](unsafeUninitializedCapacity: count) { rgba, initializedCount in
            guard let output = rgba.baseAddress, count > 0 else { return }
            let rows = VideoDecodeRows(yPlane: yPlane, chroma: chroma, output: output, yRow: yRow,
                chromaRow: chromaRow, high: high, width: width, height: height, outWidth: outWidth,
                orientation: orientation, horizontal: horizontal, vertical: vertical,
                yOffset: full ? 0 : 16 * step, yDiv: full ? fullRangeDivisor : 219 * step,
                cOffset: 128 * step, cDiv: full ? fullRangeDivisor : 224 * step,
                weights: YCbCrWeights(matrix), conversion: conversion)
            try forEachVideoRowBatch(height: outHeight) { rows.decode($0) }
            initializedCount = count
        }
    }

    private struct YCbCrWeights {
        let redFromCr: Double
        let greenFromCb: Double
        let greenFromCr: Double
        let blueFromCb: Double

        init(_ matrix: VideoMatrix) {
            // These exact numbers keep frames of ordinary video the same to the last bit.
            if matrix == .rec709 {
                (redFromCr, greenFromCb, greenFromCr, blueFromCb) = (1.5748, 0.1873242729306488, 0.4681242729306488, 1.8556)
                return
            }
            let (red, blue) = matrix.weights
            let green = 1 - red - blue
            redFromCr = 2 * (1 - red)
            blueFromCb = 2 * (1 - blue)
            greenFromCb = blueFromCb * blue / green
            greenFromCr = redFromCr * red / green
        }
    }

    private typealias ChromaInterpolation = (lower: Int, upper: Int, fraction: Double)

    // The input planes stay locked through the synchronous join. Workers
    // initialize disjoint output rows while reading from the same two planes.
    private struct VideoDecodeRows: @unchecked Sendable {
        let yPlane: UnsafeRawPointer
        let chroma: UnsafeRawPointer
        let output: UnsafeMutablePointer<Float>
        let yRow: Int
        let chromaRow: Int
        let high: Bool
        let width: Int
        let height: Int
        let outWidth: Int
        let orientation: Int
        let horizontal: [ChromaInterpolation]
        let vertical: [ChromaInterpolation]
        let yOffset: Double
        let yDiv: Double
        let cOffset: Double
        let cDiv: Double
        let weights: YCbCrWeights
        let conversion: VideoColorConversion?

        @inline(__always)
        func code(_ plane: UnsafeRawPointer, _ row: Int, _ col: Int, stride: Int) -> Double {
            if high {
                return Double(plane.load(fromByteOffset: row * stride + col * 2, as: UInt16.self) >> 6)
            }
            return Double(plane.load(fromByteOffset: row * stride + col, as: UInt8.self))
        }

        @inline(__always)
        func sampleChroma(_ x: ChromaInterpolation, _ y: ChromaInterpolation, _ channel: Int) -> Double {
            let left = 2 * x.lower + channel
            let right = 2 * x.upper + channel
            let top = code(chroma, y.lower, left, stride: chromaRow) * (1 - x.fraction)
                + code(chroma, y.lower, right, stride: chromaRow) * x.fraction
            let bottom = code(chroma, y.upper, left, stride: chromaRow) * (1 - x.fraction)
                + code(chroma, y.upper, right, stride: chromaRow) * x.fraction
            return (top * (1 - y.fraction) + bottom * y.fraction - cOffset) / cDiv
        }

        func decode(_ rows: Range<Int>) {
            for y in rows {
                let row = output.advanced(by: y * outWidth * 4)
                for x in 0..<outWidth {
                    let sx: Int, sy: Int
                    switch orientation {
                    case 2: (sx, sy) = (width - 1 - x, y)
                    case 3: (sx, sy) = (width - 1 - x, height - 1 - y)
                    case 4: (sx, sy) = (x, height - 1 - y)
                    case 5: (sx, sy) = (y, x)
                    case 6: (sx, sy) = (y, height - 1 - x)
                    case 7: (sx, sy) = (width - 1 - y, height - 1 - x)
                    case 8: (sx, sy) = (width - 1 - y, x)
                    default: (sx, sy) = (x, y)
                    }
                    let yp = (code(yPlane, sy, sx, stride: yRow) - yOffset) / yDiv
                    let cb = sampleChroma(horizontal[sx], vertical[sy], 0)
                    let cr = sampleChroma(horizontal[sx], vertical[sy], 1)
                    row.advanced(by: x * 4).initialize(to: Float(yp + weights.redFromCr * cr))
                    row.advanced(by: x * 4 + 1).initialize(to: Float(yp - weights.greenFromCb * cb - weights.greenFromCr * cr))
                    row.advanced(by: x * 4 + 2).initialize(to: Float(yp + weights.blueFromCb * cb))
                    row.advanced(by: x * 4 + 3).initialize(to: 1)
                }
                conversion?.apply(row, count: outWidth)
            }
        }
    }
}

public final class VideoFrameSource {
    let reader: AVAssetReader
    let output: AVAssetReaderTrackOutput
    let profile: VideoSource
    private let admission: VideoDecodeAdmission

    init(asset: AVURLAsset, track: AVAssetTrack, source: VideoSource, startingAt: CMTime?, endingAt: CMTime?,
         admission: VideoDecodeAdmission) throws {
        profile = source
        self.admission = admission
        reader = try AVAssetReader(asset: asset)
        if startingAt != nil || endingAt != nil {
            reader.timeRange = CMTimeRange(start: startingAt ?? source.frameIndex.coverage.start,
                                           end: endingAt ?? source.frameIndex.coverage.end)
        }
        output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: source.decoderPixelFormat
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw VideoMediaError.read("The video decoder is unable to open this track.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? VideoMediaError.read("The video decoder could not start.") }
    }

    deinit { if reader.status == .reading { reader.cancelReading() } }

    public func frame() throws -> (pts: CMTime, rgba: [Float])? {
        try Task.checkCancellation()
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) == 0 { continue }
            guard CMSampleBufferGetNumSamples(sample) == 1, let pixels = sample.imageBuffer,
                  CVPixelBufferGetWidth(pixels) == profile.width, CVPixelBufferGetHeight(pixels) == profile.height else {
                throw VideoMediaError.read("A decoded video frame has missing or mismatched picture data.")
            }
            return (sample.presentationTimeStamp, try VideoMedia.decode(pixels, source: profile))
        }
        if let error = reader.error { throw error }
        return nil
    }
}
