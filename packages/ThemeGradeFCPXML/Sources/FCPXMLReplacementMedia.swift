import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeMedia

enum FCPXMLReplacementMedia {
    static func verify(_ artifact: FCPXMLRenderedReplacement, at url: URL, originalAsset: FCPXMLAsset,
                       originalPicture: FCPXMLPictureEvidence, format: FCPXMLFormat,
                       clip: FCPXMLTimelineItem) async throws -> FCPXMLPictureEvidence {
        let export = artifact.binding.handles.exportRange
        let expectedDuration = try export.end.subtracting(export.start)
        return try await FCPXMLNativePicture.inspect(url) { source in
            guard source.sha256 == artifact.mediaSHA256 else {
                throw VideoMediaError.read("The rendered replacement SHA-256 differs from its receipt.")
            }
            guard source.codec == "prores422hq", !source.fullRange, source.orientation == 1,
                  source.width == format.width, source.height == format.height else {
                throw VideoMediaError.unsupported("Replacement must be an upright limited-range Rec.709 ProRes 422 HQ movie matching the original format.")
            }
            let range = artifact.presentationRange
            guard try range.end.subtracting(range.start) == expectedDuration else {
                throw VideoMediaError.read("Replacement receipt duration does not cover the frozen edit and handles.")
            }
            var next = range.start
            for sample in source.frameIndex.samples {
                try Task.checkCancellation()
                guard sample.pts == next, sample.duration == format.frameDuration else {
                    throw VideoMediaError.read("Replacement presentation frames differ from the frozen range and frame duration.")
                }
                next = try next.adding(sample.duration)
            }
            guard next == range.end else {
                throw VideoMediaError.read("Replacement frame coverage differs from the frozen edit and handles.")
            }
            let expectedAudio = clip.attributes["srcEnable"] == "video" ? nil : originalAsset.audioChannels
            if let expectedAudio {
                guard let audio = artifact.audio, audio.channels == expectedAudio, audio.sampleRate == originalAsset.audioRate,
                      originalPicture.audio?.supported == true, originalPicture.audio?.channels == audio.channels,
                      originalPicture.audio?.sampleRate == audio.sampleRate,
                      let native = source.audio, native.supported, native.channels == audio.channels,
                      native.sampleRate == audio.sampleRate else {
                    throw VideoMediaError.read("Replacement needs exactly one programme matching the original linked audio.")
                }
                try await verifyAudio(audio, at: url, export: export, outputStart: range.start)
            } else if artifact.audio != nil || source.audio != nil {
                throw VideoMediaError.read("Replacement contains audio for a video-only occurrence.")
            }
        }
    }

    private static func verifyAudio(_ evidence: FCPXMLReplacementAudio, at url: URL,
                                    export: RationalRange, outputStart: RationalTime) async throws {
        let rate = Int32(evidence.sampleRate)
        let start = try nearestSampleTime(export.start, rate: rate)
        let end = try nearestSampleTime(export.end, rate: rate)
        let audioDuration = try RationalTime(ticks: evidence.samples, timescale: rate)
        guard evidence.samples > 0, audioDuration == (try end.subtracting(start)),
              evidence.startRoundingDisplacement == (try start.subtracting(export.start)),
              evidence.endRoundingDisplacement == (try end.subtracting(export.end)) else {
            throw VideoMediaError.read("Replacement audio does not match the exact trimmed sample count and rounding.")
        }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard tracks.count == 1, let track = tracks.first else {
            throw VideoMediaError.read("Replacement has an ambiguous linked audio programme.")
        }
        let descriptions = try await track.load(.formatDescriptions)
        guard descriptions.count == 1, let description = descriptions.first,
              let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              stream.mFormatID == kAudioFormatLinearPCM, stream.mBitsPerChannel == 24,
              stream.mFormatFlags & kAudioFormatFlagIsFloat == 0,
              stream.mSampleRate == Double(rate), stream.mChannelsPerFrame == UInt32(evidence.channels) else {
            throw VideoMediaError.read("Replacement linked audio must be 24-bit PCM at the original rate and channel count.")
        }
        if let layout = CMAudioFormatDescriptionGetChannelLayout(description, sizeOut: nil)?.pointee {
            let ordinary = evidence.channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
            guard layout.mChannelLayoutTag == ordinary else {
                throw VideoMediaError.read("Replacement linked audio does not have the expected mono/stereo channel order.")
            }
        }
        let segments = try await track.load(.segments).filter { !$0.isEmpty }
        guard segments.count == 1, let mapping = segments.first?.timeMapping,
              mapping.source.duration == mapping.target.duration,
              try RationalTime(mapping.target.start) == outputStart,
              try RationalTime(mapping.target.duration) == audioDuration else {
            throw VideoMediaError.read("Replacement linked audio must cover the exact trimmed interval on the picture clock.")
        }
    }

    private static func nearestSampleTime(_ time: RationalTime, rate: Int32) throws -> RationalTime {
        let rounded = CMTime(value: time.ticks, timescale: time.timescale)
            .convertScale(rate, method: .roundHalfAwayFromZero)
        guard rounded.isNumeric else { throw FCPXMLTimeOverflow() }
        return try RationalTime(ticks: rounded.value, timescale: rounded.timescale)
    }
}
