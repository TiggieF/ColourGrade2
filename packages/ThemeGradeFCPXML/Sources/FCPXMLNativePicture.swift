import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeMedia

/// Verifies decoder and embedded timecode evidence for the native picture source.
enum FCPXMLNativePicture {
    static func inspect(_ url: URL) async throws -> FCPXMLPictureEvidence {
        try await inspect(url, validating: { _ in })
    }

    static func inspect(_ url: URL, expectedManagedDigest: String? = nil,
                        validating: (VideoSource) async throws -> Void) async throws -> FCPXMLPictureEvidence {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try checkLocalFile(url)
        let source = try await VideoMedia.inspect(url, expectedManagedDigest: expectedManagedDigest)
        guard let first = source.frameIndex.samples.first, let last = source.frameIndex.samples.last else {
            throw VideoMediaError.read("There are no indexed picture samples.")
        }
        let decodedFirst = try await decodedPTS(source, at: first.time)
        let decodedLast = first.pts == last.pts ? decodedFirst : try await decodedPTS(source, at: last.time)
        let timecode = try await sourceTimecode(in: url, first: first, last: last)
        try await validating(source)
        try checkLocalFile(url)
        let checkedIdentity = try VideoMedia.sourceIdentity(url)
        guard checkedIdentity.digest == source.sha256, checkedIdentity.length == source.byteLength else {
            throw VideoMediaError.read("The original picture changed during native verification.")
        }
        return FCPXMLPictureEvidence(sourceSHA256: source.sha256, width: source.orientedWidth, height: source.orientedHeight,
                                     frameIndex: source.frameIndex, decodedFirstPTS: decodedFirst, decodedLastPTS: decodedLast,
                                     sourceTimecode: timecode, audio: source.audio, nativeSource: source)
    }

    private static func checkLocalFile(_ url: URL) throws {
        guard url == url.resolvingSymlinksInPath().standardizedFileURL,
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw VideoMediaError.read("The authorized original picture no longer resolves to the selected local file.")
        }
    }

    private static func decodedPTS(_ source: VideoSource, at time: CMTime) async throws -> RationalTime {
        let reader = try await VideoMedia.openFrameSource(source, startingAt: time)
        guard let frame = try reader.frame() else { throw VideoMediaError.read("A picture boundary could not be decoded.") }
        return try RationalTime(frame.pts)
    }

    private static func sourceTimecode(in url: URL, first: VideoFrameSample,
                                       last: VideoFrameSample) async throws -> FCPXMLSourceTimecode? {
        let asset = VideoMedia.sourceAsset(url)
        let timecodeTracks = try await asset.loadTracks(withMediaType: .timecode)
        guard !timecodeTracks.isEmpty else { return nil }
        guard timecodeTracks.count == 1, let timecodeTrack = timecodeTracks.first,
              let pictureTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoMediaError.unsupported("The native source timecode track is ambiguous.")
        }
        let associated = try await pictureTrack.loadAssociatedTracks(ofType: .timecode)
        let segments = try await timecodeTrack.load(.segments).filter { !$0.isEmpty }.map(\.timeMapping)
        guard associated.map(\.trackID) == [timecodeTrack.trackID], segments.count == 1,
              let segment = segments.first, segment.source.duration == segment.target.duration else {
            throw VideoMediaError.unsupported("Use a picture with a single continuous associated timecode track.")
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: timecodeTrack, outputSettings: nil)
        guard reader.canAdd(output) else { throw VideoMediaError.read("Unable to open the native timecode track.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? VideoMediaError.read("Unable to read native source timecode.") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        func nextTimecodeSample() throws -> CMSampleBuffer? {
            while let sample = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                if CMSampleBufferGetNumSamples(sample) > 0 { return sample }
            }
            if let error = reader.error { throw error }
            return nil
        }
        guard let sample = try nextTimecodeSample(), CMSampleBufferGetNumSamples(sample) == 1,
              let format = sample.formatDescription, let data = sample.dataBuffer,
              try nextTimecodeSample() == nil, reader.status == .completed else {
            throw VideoMediaError.unsupported("The native timecode track needs one continuous timecode sample.")
        }
        let frameDuration = try RationalTime(CMTimeCodeFormatDescriptionGetFrameDuration(format))
        guard frameDuration == first.duration else {
            throw VideoMediaError.unsupported("Picture and native timecode use different frame durations.")
        }
        let sampleStart = try RationalTime(sample.presentationTimeStamp)
        let sampleDuration = try RationalTime(sample.duration)
        let sourceSegmentStart = try RationalTime(segment.source.start)
        let targetSegmentStart = try RationalTime(segment.target.start)
        let timecodePTS = try targetSegmentStart.adding(sampleStart.subtracting(sourceSegmentStart))
        let firstElapsed = try first.pts.subtracting(timecodePTS)
        let lastElapsed = try last.pts.subtracting(timecodePTS)
        let targetSegmentEnd = try targetSegmentStart.adding(RationalTime(segment.target.duration))
        let pictureEnd = try last.pts.adding(last.duration)
        guard first.pts >= targetSegmentStart, pictureEnd <= targetSegmentEnd,
              firstElapsed.ticks >= 0, try pictureEnd.subtracting(timecodePTS) <= sampleDuration,
              firstElapsed.isAligned(to: frameDuration), lastElapsed.isAligned(to: frameDuration) else {
            throw VideoMediaError.unsupported("Native timecode does not cover the indexed picture boundaries exactly.")
        }
        let frameNumber = try timecodeFrameNumber(data, subtype: CMFormatDescriptionGetMediaSubType(format))
        let initial = try frameDuration.scaled(by: frameNumber)
        let flags = CMTimeCodeFormatDescriptionGetTimeCodeFlags(format)
        return try FCPXMLSourceTimecode(first: initial.adding(firstElapsed), last: initial.adding(lastElapsed),
                                       dropFrame: flags & UInt32(kCMTimeCodeFlag_DropFrame) != 0)
    }

    private static func timecodeFrameNumber(_ data: CMBlockBuffer, subtype: FourCharCode) throws -> Int64 {
        let width: Int
        switch subtype {
        case kCMTimeCodeFormatType_TimeCode32: width = 4
        case kCMTimeCodeFormatType_TimeCode64: width = 8
        default: throw VideoMediaError.unsupported("The embedded timecode sample format is unsupported.")
        }
        var bytes = [UInt8](repeating: 0, count: width)
        guard CMBlockBufferGetDataLength(data) == width,
              CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: width, destination: &bytes) == noErr else {
            throw VideoMediaError.read("The embedded timecode sample is unreadable.")
        }
        let number = bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        return width == 8 ? Int64(bitPattern: number) : Int64(Int32(bitPattern: UInt32(number)))
    }
}
