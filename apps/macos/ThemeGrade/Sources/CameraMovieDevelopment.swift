@preconcurrency import AVFoundation
import CoreImage
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia

extension CameraDevelopment {
    static func convertMovie(_ source: VideoSource, with lut: CameraTechnicalCube?,
                             recovery: CameraRecovery, to output: URL) async throws -> VideoSource {
        guard source.audio?.supported != false else {
            throw ContractError.unsupported("This movie's audio cannot be preserved.")
        }
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
        // A camera's own LUT starts from the colours as filmed, so they must not be restored first.
        let filmed = lut == nil ? source : source.reading(as: .rec709)
        let rate = VideoStudio.exactEncoderRate(source)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
            preset: .masterProRes422HQ, preserveAudio: source.audio != nil,
            expectedFrameRateNumerator: rate.0, expectedFrameRateDenominator: rate.1,
            sourcePixelFormat: source.decoderPixelFormat)
        let result = try await VideoEncoder.encode(source: source.url, destination: output, options: options, transform: { sample in
            guard let buffer = sample.imageBuffer,
                  CVPixelBufferGetPixelFormatType(buffer) == source.decoderPixelFormat,
                  CVPixelBufferGetWidth(buffer) == source.width, CVPixelBufferGetHeight(buffer) == source.height,
                  let point = source.frameIndex.containing(sample.presentationTimeStamp),
                  point.time == sample.presentationTimeStamp else {
                throw ContractError.invalid("The camera decoder changed range, format, dimensions or timing.")
            }
            var pixels = try VideoMedia.decode(buffer, source: filmed)
            try recovery.apply(to: &pixels, domain: lut == nil ? .rec709 : .logCodes)
            if let lut { pixels = try lut.convert(pixels, forVideo: true) }
            return try VideoOutputPixels.pack(pixels, sourceWidth: geometry.width, sourceHeight: geometry.height,
                                              geometry: geometry, format: options.preset.outputPixelFormat)
        }, isCancelled: { Task.isCancelled })
        let checked = try await VideoMedia.inspect(output)
        guard checked.sha256 == result.outputSHA256, checked.width == geometry.width, checked.height == geometry.height,
              checked.frameIndex.samples.count == source.frameIndex.samples.count,
              checked.audio?.channels == source.audio?.channels, checked.audio?.sampleRate == source.audio?.sampleRate,
              zip(checked.frameIndex.samples, source.frameIndex.samples).allSatisfy({ processed, original in
                  processed.time == CMTimeSubtract(original.time, source.frameIndex.coverage.start) && processed.length == original.length
              }) else { throw ContractError.invalid("The developed movie failed verification of video timing or audio.") }
        return checked
    }

    static func developSequence(_ frames: [URL], first: CameraRawFrame, fps: Int,
                                to output: URL, progress: SequenceProgress? = nil) async throws -> (digest: String, movie: VideoSource) {
        if let detected = first.settings.mosaic?.frameRate, detected != fps {
            throw ContractError.invalid("The DNG metadata declares \(detected) fps. Check the recording before choosing its frame rate.")
        }
        let width = first.width, height = first.height
        guard max(width, height) <= 4096, min(width, height) <= 2160,
              let linear = CGColorSpace(name: first.recovery.enabled ? CGColorSpace.extendedLinearSRGB : CGColorSpace.linearSRGB) else {
            throw ContractError.unsupported("The full-resolution DNG sequence must fit within 4096 × 2160.")
        }
        let geometry = try VideoOutputGeometry(sourceWidth: width, sourceHeight: height, review: false)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        let track = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.proRes422HQ,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        ])
        track.mediaTimeScale = Int32(fps * 1000)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: track, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(track) else { throw ContractError.unsupported("This Mac cannot write ProRes 422 HQ.") }
        writer.add(track)
        guard writer.startWriting() else { throw writer.error ?? ContractError.invalid("Cannot start CinemaDNG development.") }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        let context = CIContext(options: [.cacheIntermediates: false])
        let interval = CMTime(value: 1, timescale: Int32(fps))
        var digests = [String]()
        for (index, file) in frames.enumerated() {
            try Task.checkCancellation()
            let deadline = ContinuousClock.now.advanced(by: .seconds(30))
            while !track.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < deadline else {
                    throw writer.error ?? ContractError.invalid("The CinemaDNG writer stopped accepting frames.")
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            try autoreleasepool {
                let frame = index == 0 ? first : try CameraRawFrame.read(file, exposure: first.settings.exposure, recovery: first.recovery)
                try frame.verify(settings: first.settings, width: width, height: height, frame: index + 1)
                try Task.checkCancellation()
                var pixels = [Float](repeating: 0, count: width * height * 4)
                pixels.withUnsafeMutableBytes {
                    context.render(frame.image, toBitmap: $0.baseAddress!, rowBytes: width * 16,
                                   bounds: frame.image.extent, format: .RGBAf, colorSpace: linear)
                }
                try Task.checkCancellation()
                guard pixels.allSatisfy(\.isFinite), stride(from: 3, to: pixels.count, by: 4).allSatisfy({ pixels[$0] == 1 }) else {
                    throw ContractError.invalid("The RAW decoder did not render a complete frame at \(index + 1).")
                }
                if frame.recovery.enabled { try frame.recovery.apply(to: &pixels, domain: .rawLinear) }
                let packed = try VideoOutputPixels.pack(pixels, sourceWidth: width, sourceHeight: height, geometry: geometry,
                                                        format: VideoEncodePreset.masterProRes422HQ.outputPixelFormat)
                guard adaptor.append(packed, withPresentationTime: CMTimeMultiply(interval, multiplier: Int32(index))) else {
                    throw writer.error ?? ContractError.invalid("Cannot append developed DNG frame \(index + 1).")
                }
                digests.append(frame.digest)
            }
            if index.isMultiple(of: 12) || index + 1 == frames.count {
                await progress?(index + 1, frames.count)
            }
        }
        try Task.checkCancellation()
        track.markAsFinished()
        writer.endSession(atSourceTime: CMTimeMultiply(interval, multiplier: Int32(frames.count)))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? ContractError.invalid("The CinemaDNG movie was incomplete.") }
        try Task.checkCancellation()
        let movie = try await VideoMedia.inspect(output)
        guard movie.codec == "prores422hq", movie.audio == nil, movie.width == width, movie.height == height,
              movie.frameIndex.samples.count == frames.count,
              movie.frameIndex.samples.enumerated().allSatisfy({ index, sample in
                  sample.time == CMTimeMultiply(interval, multiplier: Int32(index)) && sample.length == interval
              }) else { throw ContractError.invalid("The developed CinemaDNG sequence failed verification.") }
        return (ContentDigest.sha256(try CanonicalJSON.encode(digests)), movie)
    }
}
