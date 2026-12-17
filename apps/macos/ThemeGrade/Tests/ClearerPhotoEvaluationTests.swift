import Foundation
import Testing
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia

/// Makes photos clearer for tools/evaluation/clearer.py. It runs only when THEMEGRADE_EVAL_CLEARER names a folder with
/// a pairs.json.
@Suite struct ClearerPhotoEvaluationTests {
    private struct Case: Decodable { let id: String; let photo: String; let preview: Bool? }
    private struct Answer: Encodable { let id: String; let blur: Double; let grain: Double; let noise: [Double]; let measure: Double; let apply: Double }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["THEMEGRADE_EVAL_CLEARER"] != nil,
                   "Needs the photos that tools/evaluation/clearer.py prepares."))
    func makeClearer() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["THEMEGRADE_EVAL_CLEARER"] ?? "")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: folder.appending(path: "pairs.json")))
        let clock = ContinuousClock()
        var answers: [Answer] = []
        for item in cases {
            let photo = try StillMedia.open(folder.appending(path: item.photo), declareSRGB: true)
            var start = clock.now
            let reading = try PhotoDetail.measure(photo.rgba, width: photo.width, height: photo.height)
            let measure = (clock.now - start) / .seconds(1)
            var detail = DetailV1(sharpness: 1, texture: 0, blur: reading.blur, edge: max(photo.width, photo.height),
                                  grain: reading.grain, noise: reading.noise)
            var apply = 0.0
            for (name, texture) in [("sharp", 0.0), ("auto", 0.5)] {
                detail.texture = texture
                start = clock.now
                let result = try PhotoDetail.apply(detail, to: photo.rgba, width: photo.width, height: photo.height)
                apply = (clock.now - start) / .seconds(1)
                try StillMedia.encode(result, width: photo.width, height: photo.height, preset: .png)
                    .write(to: folder.appending(path: "\(item.id).\(name).png"))
                // What the app shows, and the exported photo shrunk to that size.
                guard name == "auto", item.preview == true else { continue }
                let small = photo.preview()
                let shown = try PhotoDetail.apply(detail, to: small.rgba, width: small.width, height: small.height)
                let saved = try StillMedia.open(folder.appending(path: "\(item.id).auto.png")).preview()
                for (kind, pixels) in [("preview", shown), ("shrunk", saved.rgba)] {
                    try StillMedia.encode(pixels, width: small.width, height: small.height, preset: .png)
                        .write(to: folder.appending(path: "\(item.id).\(kind).png"))
                }
            }
            answers.append(Answer(id: item.id, blur: reading.blur, grain: reading.grain, noise: reading.noise, measure: measure, apply: apply))
        }
        try JSONEncoder().encode(answers).write(to: folder.appending(path: "answers.json"))
    }
}
