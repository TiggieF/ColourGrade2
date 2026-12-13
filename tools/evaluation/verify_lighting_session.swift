import AppKit
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
@testable import ThemeGrade

/// Measure a fixed patch that is disjoint from the meter. Both sides use
/// precisely the same fitted creative table. No original media is modified.
private struct FieldCase: Decodable {
    let clip: String
    let reference: String
    let frames: [Int]
    let meter: [Int]
    let holdout: [Int]
    let adaptBalance: Bool
    let lookStrength: Double
    let maximumP95EV: Double
    let maximumP95Chroma: Double
    let minimumCoverage: Double

    func area(_ v: [Int]) throws -> StillReferenceRectangle {
        guard v.count == 4 else { throw ContractError.invalid("A patch needs four coordinates in millionths.") }
        let box = StillReferenceRectangle(v[0], v[1], v[2], v[3])
        guard box.isValid else { throw ContractError.invalid("Invalid patch bounds.") }
        return box
    }

    func validate() throws {
        let a = try area(meter), b = try area(holdout)
        guard lookStrength > 0, lookStrength <= 1,
              a.maxX <= b.minX || a.maxY <= b.minY || a.minX >= b.maxX || a.minY >= b.maxY,
              (2...5).contains(frames.count), frames == Set(frames).sorted(), frames[0] >= 0,
              frames.last! - frames[0] < 10_000, maximumP95EV.isFinite, maximumP95EV > 0,
              maximumP95Chroma.isFinite, maximumP95Chroma > 0, minimumCoverage > 0, minimumCoverage <= 1 else {
            throw ContractError.invalid("Use disjoint patches, two to five ordered frames in one shot and finite positive thresholds.")
        }
    }
}

private struct FieldResult: Encodable {
    struct Sample: Encodable {
        let index: Int
        let time: RationalTime
        let ev: Double?
        let chroma: Double?
        let clippedPixels: UInt64
        let lutInputClipped: UInt64
        let inputClipped: UInt64
    }

    struct Scan: Encodable {
        let samples: [Sample]
        let framesVerified: Int
        let p95EV: Double?
        let p95Chroma: Double?

        init(_ report: ReferenceDrift.Report) {
            samples = report.frames.map { row in
                Sample(index: row.id, time: row.pts, ev: row.difference?.exposure, chroma: row.difference?.colour,
                       clippedPixels: row.diagnostics.pixelsClipped, lutInputClipped: row.diagnostics.lutDomainClipped,
                       inputClipped: row.diagnostics.inputRangeClipped)
            }
            func p95(_ numbers: [Double]) -> Double? {
                guard !numbers.isEmpty else { return nil }
                return numbers.sorted()[Int(ceil(Double(numbers.count) * 0.95)) - 1]
            }
            let differences = report.frames.compactMap(\.difference)
            framesVerified = differences.count
            p95EV = p95(differences.map { abs($0.exposure) })
            p95Chroma = p95(differences.map(\.colour))
        }
    }
    let caseSHA256: String
    let clipSHA256: String
    let referenceSHA256: String
    let lookSHA256: String
    let fixed: Scan
    let adapted: Scan
    let passed: Bool
}

@main
private enum CheckSession {
    @MainActor static func main() async {
        do {
            NSApplication.shared.setActivationPolicy(.prohibited)
            let url = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
            let bytes = try Data(contentsOf: url)
            let spec = try JSONDecoder().decode(FieldCase.self, from: bytes)
            try spec.validate()
            let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            let result = try await run(spec, relativeTo: url.deletingLastPathComponent(), root: root,
                                       digest: ContentDigest.sha256(bytes))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
            try encoder.encode(result).write(to: root.appending(path: "report.json"), options: .withoutOverwriting)
            print("Frames", result.adapted.samples.count, "verified", result.adapted.framesVerified,
                  "p95 absolute EV", result.fixed.p95EV as Any, "→", result.adapted.p95EV as Any,
                  "p95 chroma", result.fixed.p95Chroma as Any, "→", result.adapted.p95Chroma as Any)
            if !result.passed { throw ContractError.invalid("The field case missed its declared thresholds. Inspect report.json.") }
        } catch {
            print("Lighting verification failed.", error.localizedDescription)
            exit(1)
        }
    }

    @MainActor private static func run(_ spec: FieldCase, relativeTo directory: URL, root: URL,
                                       digest: String) async throws -> FieldResult {
        _ = try await NativeCapabilities.current()
        let studio = Studio(root: root.appending(path: "Library"), acquireMetalRenderer: { try ColorRenderer(backend: .cpu) })
        let video = VideoStudio(studio: studio)
        defer { video.close() }
        video.open(URL(fileURLWithPath: spec.clip, relativeTo: directory).standardizedFileURL)
        await video.operation?.value
        await video.frameTask?.value
        guard let movie = video.source, let start = spec.frames.first, let end = spec.frames.last,
              movie.frameIndex.samples.indices.contains(end) else {
            throw ContractError.invalid(video.issue ?? "The clip does not contain all requested frames.")
        }
        studio.importStill(URL(fileURLWithPath: spec.reference, relativeTo: directory).standardizedFileURL,
                           asReference: true)
        guard studio.error == nil, let reference = studio.reference else {
            throw ContractError.invalid(studio.error ?? "The reference could not be loaded. Select a colour-tagged SDR photo.")
        }
        video.rangeStart = start
        video.rangeEnd = end + 1
        video.seek(start)
        await video.frameTask?.value
        let session = try MultiFrameCalibration.capture(video)
        var settings = MultiFrameCalibration.Settings(frames: Set(spec.frames), patch: try spec.area(spec.meter),
                                                        balance: spec.adaptBalance)
        settings.look.strength = spec.lookStrength
        let review = try await session.analyse(settings)
        try session.apply(review, settings: settings, checked: settings.frames, video: video)
        await video.frameTask?.value
        let area = try spec.area(spec.holdout)
        func read() async throws -> FieldResult.Scan {
            let check = try ReferenceDrift.capture(video)
            let report = try await check.analyse(.patch(area))
            try check.check(report, video: video)
            guard report.frames.map(\.id) == Array(start...end) else {
                throw ContractError.invalid("The verification range differs from the selected shot.")
            }
            return FieldResult.Scan(report)
        }
        print("Checking adapted grade at strength", spec.lookStrength)
        let adapted = try await read()
        var fixed = session.request.base
        fixed.globalLUT = review.recipe.globalLUT
        if fixed != review.recipe {
            studio.commit(fixed, label: "Fixed look control")
            video.synchronizeGrade()
            await video.frameTask?.value
        }
        guard studio.error == nil, video.recipe == fixed else {
            throw ContractError.invalid(studio.error ?? "Could not isolate lighting keys from the creative grade.")
        }
        print("Checking fixed grade")
        let control = try await read()
        let coverage = Double(adapted.framesVerified) / Double(adapted.samples.count)
        let passed = coverage >= spec.minimumCoverage && (adapted.p95EV ?? .infinity) <= spec.maximumP95EV
            && (adapted.p95Chroma ?? .infinity) <= spec.maximumP95Chroma
        return .init(caseSHA256: digest, clipSHA256: movie.sha256, referenceSHA256: reference.sourceDigest,
                     lookSHA256: review.cube.digest, fixed: control, adapted: adapted, passed: passed)
    }
}
