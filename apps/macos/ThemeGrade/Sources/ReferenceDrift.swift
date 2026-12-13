import CoreGraphics
import CoreMedia
import Foundation
import simd
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Read-only verification of a saved grade. Clipping is taken from the complete
/// oriented render, while colour measurements use bounded sRGB analysis images.
struct ReferenceDrift: Identifiable, Sendable {
    let request: LookCalibration
    let movie: LookCalibration.Movie
    let selection: LightingSelection
    let anchorImage: CGImage
    let referenceImage: CGImage
    private let library: Studio.SourceLibrary
    private static let analysisEdge = 384
    var id: UUID { request.id }

    enum Target: Equatable, Sendable {
        case reference
        case anchor
        case patch(StillReferenceRectangle)
    }

    struct Difference: Equatable, Sendable {
        /// Distance in the CIELAB a*, b* plane, separate from the lightness axis.
        let colour: Double
        /// Signed stops. Positive values indicate a brighter rendered subject.
        let exposure: Double
        let samples: Int
    }

    struct Limits: Equatable, Sendable {
        var colour = 4.0
        var exposure = 0.25
    }

    enum Flag: String, Hashable, Sendable {
        case unknown = "Unverified"
        case colour = "Colour"
        case light = "Light"
        case source = "Input clip"
        case lut = "LUT clip"
        case output = "Output clip"
    }

    struct Reading: Identifiable, Sendable {
        let id: Int
        let pts: RationalTime
        let difference: Difference?
        let diagnostics: RenderDiagnostics

        func flags(_ limits: Limits) -> [Flag] {
            var issues = [Flag]()
            if let difference {
                if difference.colour > limits.colour { issues.append(.colour) }
                if abs(difference.exposure) > limits.exposure { issues.append(.light) }
            } else {
                issues.append(.unknown)
            }
            if diagnostics.inputRangeClipped > 0 { issues.append(.source) }
            if diagnostics.lutDomainClipped > 0 { issues.append(.lut) }
            if diagnostics.pixelsClipped > 0 { issues.append(.output) }
            return issues
        }
    }

    struct Report: Sendable {
        fileprivate let requestID: UUID
        fileprivate let version: VideoSourceVersion
        let target: Target
        let frames: [Reading]
    }

    @MainActor static func capture(_ video: VideoStudio) throws -> Self {
        let request = try LookCalibration.capture(video.studio, video: video)
        guard let movie = request.movie, let image = video.image,
              let selection = video.lightingSelection(mask: nil),
              (1...10_000).contains(selection.range.count) else {
            throw ContractError.invalid("Pause in one shot. Set an in and out range of up to 10,000 frames.")
        }
        let state = try request.check(video.studio, video: video)
        let target = request.target
        let reference = try StillMedia.displayImage(target.rgba, width: target.width, height: target.height)
        return Self(request: request, movie: movie, selection: selection, anchorImage: image,
                    referenceImage: reference, library: Studio.SourceLibrary(state))
    }

    @MainActor func check(_ report: Report, video: VideoStudio) throws {
        guard report.requestID == id, selection == video.lightingSelection(mask: nil) else {
            throw ContractError.invalid("The shot or grade changed. Run the check again.")
        }
        _ = try request.check(video.studio, video: video)
        try report.version.checkCurrent()
    }

    @MainActor func go(to index: Int, report: Report, video: VideoStudio) throws {
        try check(report, video: video)
        guard selection.range.contains(index), report.frames[index - selection.range.lowerBound].id == index else {
            throw ContractError.invalid("Choose a verified index in this shot.")
        }
        video.previewMode = .result
        video.seek(index)
    }

    func analyse(_ target: Target, progress: @MainActor @Sendable (Int) -> Void = { _ in }) async throws -> Report {
        try Task.checkCancellation()
        let source = movie.source
        let range = selection.range
        let frames = source.frameIndex.samples
        let first = frames[range.lowerBound]
        let last = frames[range.upperBound - 1]
        let end = CMTimeAdd(last.time, last.length)
        var verifier = VideoPreviewSourceVerifier()
        let version = try verifier.verify(source)
        let sourceRange = try RationalRange(start: first.pts, end: RationalTime(end))
        let plan = try request.base.hasSpatialEdits ?
            library.freezeLocalGrade(gradeID: selection.clip.workingGradeID, sourceRange: sourceRange) : nil
        try plan?.validateExport(recipe: request.base, sourceDigest: source.sha256,
                                 frameIndexDigest: selection.index, sourceRange: sourceRange)
        let renderer = try ColorRenderer(backend: .cpu)
        let goal: StillImage
        switch target {
        case .reference:
            goal = request.target.preview(maxEdge: Self.analysisEdge)
        case .anchor, .patch:
            goal = try await renderAnchor(renderer, plan: plan)
            if case .patch(let area) = target, try Self.patchSamples(goal, goal, area: area) == nil {
                throw ContractError.invalid("Choose a larger, evenly lit patch with visible detail away from black or clipped values.")
            }
        }
        var rows = [Reading]()
        rows.reserveCapacity(range.count)
        let decoder = try await VideoMedia.openFrameSource(source, startingAt: first.time, endingAt: end)
        var lastUpdate = ProcessInfo.processInfo.systemUptime
        for index in range {
            try Task.checkCancellation()
            let frame = frames[index]
            // Only seek preroll may be skipped. Gaps, extra frames and reordered
            // timestamps during the sequential pass invalidate the report.
            var decoded = try decoder.frame()
            if index == range.lowerBound {
                while let time = decoded?.pts, time < first.time { decoded = try decoder.frame() }
            }
            guard let decoded, decoded.pts == frame.time else { throw Self.frameMismatch }
            let (image, diagnostics) = try render(decoded.rgba, frame: frame, renderer: renderer, plan: plan)
            let difference: Difference?
            switch target {
            case .patch(let area):
                difference = try Self.patchSamples(image, goal, area: area)
            case .reference, .anchor:
                difference = try Self.aligned(image, goal)
            }
            rows.append(.init(id: index, pts: frame.pts, difference: difference, diagnostics: diagnostics))
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastUpdate >= 0.15 || index == range.upperBound - 1 {
                try version.checkCurrent()
                await progress(rows.count)
                lastUpdate = now
            }
        }
        try Task.checkCancellation()
        try version.checkCurrent()
        return Report(requestID: id, version: version, target: target, frames: rows)
    }

    private static var frameMismatch: VideoMediaError {
        .read("A decoded frame did not match the saved source index. No partial report was kept.")
    }

    private func renderAnchor(_ renderer: ColorRenderer, plan: FrozenLocalGrade?) async throws -> StillImage {
        let anchor = movie.frame
        let decoder = try await VideoMedia.openFrameSource(movie.source, startingAt: anchor.time)
        while let decoded = try decoder.frame() {
            if decoded.pts < anchor.time { continue }
            guard decoded.pts == anchor.time else { break }
            return try render(decoded.rgba, frame: anchor, renderer: renderer, plan: plan).0
        }
        throw Self.frameMismatch
    }

    private func render(_ pixels: [Float], frame: VideoFrameSample, renderer: ColorRenderer,
                        plan: FrozenLocalGrade?) throws -> (StillImage, RenderDiagnostics) {
        let source = movie.source
        let result = try VideoStudio.renderGradedVideoFrame(pixels, width: source.orientedWidth,
            height: source.orientedHeight, recipe: request.base.resolved(at: frame.pts),
            renderer: renderer, lut: request.savedLUT, frame: frame, localGrade: plan, viewProfile: .sRGB)
        let image = VideoMedia.preview(result.rgba, source: source, maxEdge: Self.analysisEdge, profile: .sRGB)
        return (image, result.diagnostics)
    }

    // An unrelated image is never treated as a correspondence. A separate,
    // explicitly marked patch on the approved frame is available for these shots.
    static func aligned(_ image: StillImage, _ target: StillImage) throws -> Difference? {
        guard let alignment = try ReferenceAlignment.estimate(source: image.rgba, width: image.width, height: image.height,
            reference: target.rgba, referenceWidth: target.width, referenceHeight: target.height) else { return nil }
        var values = Differences()
        // Keep the same withheld tiles used by the full-look fit.
        for (i, pair) in alignment.validation.enumerated() {
            if i.isMultiple(of: 1024) { try Task.checkCancellation() }
            values.add(pair.source, pair.target)
        }
        return values.result(stablePatch: false)
    }

    static func patchSamples(_ image: StillImage, _ anchor: StillImage, area: StillReferenceRectangle) throws -> Difference? {
        guard area.isValid, image.width == anchor.width, image.height == anchor.height else { return nil }
        let scale = StillReferenceRectangle.maximum
        let left = (area.minX * image.width + scale - 1) / scale, right = area.maxX * image.width / scale
        let top = (area.minY * image.height + scale - 1) / scale, bottom = area.maxY * image.height / scale
        guard left < right, top < bottom else { return nil }
        let step = max(1, Int(ceil(sqrt(Double((right - left) * (bottom - top)) / 4096))))
        var values = Differences()
        for y in stride(from: top, to: bottom, by: step) {
            try Task.checkCancellation()
            for x in stride(from: left, to: right, by: step) {
                let i = (y * image.width + x) * 4
                func rgb(_ image: StillImage) -> SIMD3<Double> {
                    SIMD3(Double(image.rgba[i]), Double(image.rgba[i+1]), Double(image.rgba[i+2]))
                }
                guard image.rgba[i+3] >= 0.99, anchor.rgba[i+3] >= 0.99 else { return nil }
                values.add(rgb(image), rgb(anchor))
            }
        }
        return values.result(stablePatch: true)
    }

    private struct Differences {
        var total = 0
        var chroma = [Double]()
        var stops = [Double]()
        var light = [Double]()

        mutating func add(_ a: SIMD3<Double>, _ b: SIMD3<Double>) {
            total += 1
            guard a.min() >= 0, b.min() >= 0, a.max() < 0.999, b.max() < 0.999 else { return }
            let current = measure(a), target = measure(b)
            guard min(current.y, target.y) > 0.002 else { return }
            chroma.append(simd_distance(current.ab, target.ab))
            stops.append(log2(current.y / target.y))
            light.append(log2(current.y))
        }

        func result(stablePatch: Bool) -> Difference? {
            let count = chroma.count
            guard count >= 16, count * 5 >= total * (stablePatch ? 4 : 2) else { return nil }
            let c = chroma.sorted(), e = stops.sorted()
            if stablePatch {
                let luminance = light.sorted()
                let lo = count / 10, hi = count - 1 - lo
                guard luminance[hi] - luminance[lo] <= 0.5, e[hi] - e[lo] <= 0.5, c[hi] - c[lo] <= 8 else { return nil }
            }
            func median(_ data: [Double]) -> Double { (data[(count - 1) / 2] + data[count / 2]) * 0.5 }
            return Difference(colour: median(c), exposure: median(e), samples: count)
        }

        /// Encoded sRGB to linear Rec.709 luminance and D65 CIELAB chromatic axes.
        private func measure(_ rgb: SIMD3<Double>) -> (y: Double, ab: SIMD2<Double>) {
            func linear(_ c: Double) -> Double {
                c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            func f(_ t: Double) -> Double {
                t > 216.0 / 24389 ? cbrt(t) : (24389.0 / 27 * t + 16) / 116
            }
            let light = SIMD3(linear(rgb.x), linear(rgb.y), linear(rgb.z))
            let x = f(simd_dot(light, SIMD3(0.4124564, 0.3575761, 0.1804375)) / 0.95047)
            let y = simd_dot(light, SIMD3(0.2126729, 0.7151522, 0.0721750))
            let z = f(simd_dot(light, SIMD3(0.0193339, 0.1191920, 0.9503041)) / 1.08883)
            let fy = f(y)
            return (y, SIMD2(500 * (x - fy), 200 * (fy - z)))
        }
    }
}
