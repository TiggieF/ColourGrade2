import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
@testable import ThemeGrade

/// N20: the app's own same-scene decision on the picture pairs that `tools/evaluation/same_scene.py` prepares.
/// Skipped without them.
struct SameSceneEvaluationTests {
    private struct Pair: Decodable {
        let id: String
        let photo: String
        let reference: String
    }

    private struct Answer: Encodable {
        let id: String
        let chosen: Bool
        let gentle: Bool
        let before: Double?
        let after: Double?
        let seconds: Double
    }

    private static let folder = ProcessInfo.processInfo.environment["THEMEGRADE_EVAL_SAME_SCENE"]

    @Test(.enabled(if: folder != nil, "Needs the photos that tools/evaluation/same_scene.py prepares.")) func decidesOnPreparedPairs() async throws {
        let folder = URL(fileURLWithPath: try #require(Self.folder))
        let pairs = try JSONDecoder().decode([Pair].self, from: Data(contentsOf: folder.appending(path: "pairs.json")))
        let workers = Int(ProcessInfo.processInfo.environment["THEMEGRADE_EVAL_WORKERS"] ?? "") ?? 8
        let answers = try await withThrowingTaskGroup(of: [Answer].self) { group in
            for worker in 0..<workers {
                group.addTask {
                    try stride(from: worker, to: pairs.count, by: workers).map { try Self.answer(pairs[$0], folder) }
                }
            }
            return try await group.reduce(into: []) { $0 += $1 }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(answers.sorted { $0.id < $1.id }).write(to: folder.appending(path: "answers.json"))
    }

    private static func answer(_ pair: Pair, _ folder: URL) throws -> Answer {
        let photo = try StillMedia.open(folder.appending(path: pair.photo), declareSRGB: true).preview()
        let reference = try StillMedia.open(folder.appending(path: pair.reference), declareSRGB: true)
        let plain = RecipeV1(sourceAssetID: UUIDv7.make(), clipInstanceID: UUIDv7.make(), inputProfileID: .sRGB)
        let clock = ContinuousClock(), started = clock.now
        let match = try SameSceneLook.find(sample: photo, recipe: plain, plan: nil, reference: reference)
        let seconds = (clock.now - started) / .seconds(1)
        if let match {
            var graded = plain
            graded.globalLUT = try match.cube.reference()
            let shown = try ColorRenderer(backend: .cpu).render(photo.rgba, width: photo.width, height: photo.height, recipe: graded,
                                                               lut: match.cube, viewProfile: .sRGB)
            try StillMedia.encode(shown.rgba, width: photo.width, height: photo.height, preset: .png)
                .write(to: folder.appending(path: "\(pair.id).result.png"))
        }
        return Answer(id: pair.id, chosen: match != nil, gentle: match?.gentle == true, before: match?.before, after: match?.after, seconds: seconds)
    }
}
