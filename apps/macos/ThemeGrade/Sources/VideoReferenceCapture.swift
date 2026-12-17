import CoreMedia
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

struct VideoReferenceCapture: Sendable {
    private struct Frame: Sendable {
        let index: Int
        let width: Int
        let height: Int
        let png: Data
    }

    private let source: VideoSource
    private let version: VideoSourceVersion
    private let frames: [Frame]

    static func representativeSamples(in frameIndex: VideoFrameIndex, from first: Int, through last: Int) throws -> [Int] {
        let samples = frameIndex.samples
        guard samples.indices.contains(first), samples.indices.contains(last), first < last else {
            throw ContractError.invalid("Choose an Out frame after the In frame.")
        }
        guard last - first > 1 else { return [first, last] }

        let start = samples[first].time
        let end = samples[last].time
        // Binary search for the first interior timestamp at or after the temporal midpoint.
        var low = first + 1
        var high = last
        while low < high {
            let middle = low + (high - low) / 2
            let time = samples[middle].time
            if CMTimeSubtract(time, start) < CMTimeSubtract(end, time) { low = middle + 1 }
            else { high = middle }
        }

        let interior: Int
        if low == first + 1 { interior = low }
        else if low == last { interior = low - 1 }
        else {
            // Comparing the endpoint distances avoids rounding fractional midpoint ticks.
            let before = CMTimeSubtract(samples[low - 1].time, start)
            let after = CMTimeSubtract(end, samples[low].time)
            interior = before >= after ? low - 1 : low
        }
        return [first, interior, last]
    }

    static func preview(source: VideoSource, index: Int, renderer: ColorRenderer) async throws -> StillImage {
        var verifier = VideoPreviewSourceVerifier()
        let version = try verifier.verify(source)
        let frame = try await decode(source: source, version: version, index: index, renderer: renderer)
        return try StillMedia.open(frame.png)
    }

    static func prepare(source: VideoSource, indices: [Int], renderer: ColorRenderer) async throws -> Self {
        guard (1...3).contains(indices.count), Set(indices).count == indices.count else {
            throw ContractError.invalid("Choose one to three distinct reference frames.")
        }
        try Task.checkCancellation()
        var verifier = VideoPreviewSourceVerifier()
        let version = try verifier.verify(source)
        var frames: [Frame] = []
        for index in indices {
            frames.append(try await decode(source: source, version: version, index: index, renderer: renderer))
        }
        try Task.checkCancellation()
        return Self(source: source, version: version, frames: frames)
    }

    func publish(in state: ProjectCoordinator, project: ProjectRecord, primary: Int,
                 facets: [String], strength: Double, retaining: [ReferenceInput] = [],
                 development: Data? = nil) throws -> CommandReceipt {
        try Task.checkCancellation()
        try version.checkCurrent()
        guard let choice = frames.firstIndex(where: { $0.index == primary }) else {
            throw ContractError.invalid("Choose a sampled frame for offline matching.")
        }
        guard frames.count + retaining.count <= 3 else {
            throw ContractError.invalid("Remove a reference before adding another. You can keep up to three.")
        }
        let coverage = source.frameIndex.coverage
        var input = try VideoAssetInput(url: source.url, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: RationalTime(coverage.start), sourceEnd: RationalTime(coverage.end),
            frameIndex: CanonicalJSON.encode(source.frameIndex), codec: source.codec, bitDepth: source.bitDepth,
            orientation: source.orientation, expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
        input.development = development
        input.colorFormat = source.colorFormat.rawValue
        var ordered = frames
        let primaryFrame = ordered.remove(at: choice)
        ordered.insert(primaryFrame, at: 0)
        let references = ordered.map { frame in
            ReferenceInput(sourceAssetID: input.id, imagePNG: frame.png, width: frame.width, height: frame.height,
                           facets: facets, strength: strength, sampleIndex: frame.index)
        }
        _ = try state.importReferenceVideo(projectID: project.id, expectedRevision: project.revision, asset: input)
        try Task.checkCancellation()
        try version.checkCurrent()
        return try state.setReferenceSelection(projectID: project.id, expectedRevision: project.revision,
                                               references: references + retaining)
    }

    private static func decode(source: VideoSource, version: VideoSourceVersion, index: Int,
                               renderer: ColorRenderer) async throws -> Frame {
        try Task.checkCancellation()
        guard source.frameIndex.samples.indices.contains(index) else {
            throw VideoMediaError.read("The selected reference frame is outside the presentation index.")
        }
        let item = source.frameIndex.samples[index]
        try version.checkCurrent()
        let decoder = try await VideoMedia.openFrameSource(source, startingAt: item.time)
        guard let decoded = try decoder.frame(), decoded.pts == item.time else {
            throw VideoMediaError.read("The selected reference presentation frame could not be decoded.")
        }
        try version.checkCurrent()
        try Task.checkCancellation()
        let proxy = VideoMedia.preview(decoded.rgba, source: source)
        let base = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(),
                            inputProfileID: .rec709, outputProfileID: .sRGB)
        let converted = try renderer.render(proxy.rgba, width: proxy.width, height: proxy.height,
                                           recipe: base, viewProfile: .sRGB)
        let png = try StillMedia.encode(converted.rgba, width: proxy.width, height: proxy.height, preset: .png)
        try version.checkCurrent()
        return Frame(index: index, width: proxy.width, height: proxy.height, png: png)
    }
}
