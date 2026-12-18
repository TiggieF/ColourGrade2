import Foundation
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Blurred photos and near copies found in the Overview, as suggestions. Nothing is removed (N27).
struct TidyResult: Equatable {
    var blurred: Set<UUID> = []
    /// Each near copy, and the earlier photo it looks like.
    var copies: [UUID: UUID] = [:]
    var looked = 0
    var marked: Set<UUID> { blurred.union(copies.keys) }
}

enum TidyMeasure {
    /// Looks at every photo, several at a time, in the order given. `progress` gets how many are done.
    static func look(_ items: [(clip: ClipRecord, asset: AssetRecord)], library: Studio.SourceLibrary,
                     progress: @escaping @Sendable @MainActor (Int) -> Void) async throws -> TidyResult {
        let photos = items.filter { $0.asset.mediaKind == .still }
        let readings = try await withThrowingTaskGroup(of: (Int, Double, TidyUp.Fingerprint)?.self) { group in
            var results: [(Int, Double, TidyUp.Fingerprint)] = []
            var next = 0, done = 0
            let width = max(1, ProcessInfo.processInfo.activeProcessorCount - 2)
            func add() {
                guard next < photos.count else { return }
                let index = next, asset = photos[index].asset
                next += 1
                group.addTask {
                    try Task.checkCancellation()
                    guard let image = try? library.readStillPreview(asset, maxEdge: 1600) else { return nil }
                    let detail = try? PhotoDetail.measure(image.rgba, width: image.width, height: image.height)
                    // Blur in pixels at 1,600 on the long side, whatever the photo's size.
                    let blur = (detail?.blur ?? 0) * 1600 / Double(max(image.width, image.height))
                    return (index, blur, TidyUp.fingerprint(image.rgba, width: image.width, height: image.height))
                }
            }
            for _ in 0..<width { add() }
            while let result = try await group.next() {
                if let result { results.append(result) }
                done += 1
                await progress(done)
                add()
            }
            return results.sorted { $0.0 < $1.0 }
        }
        var result = TidyResult(looked: photos.count)
        for (index, blur, _) in readings where blur >= TidyUp.blurLimit { result.blurred.insert(photos[index].clip.id) }
        let copies = TidyUp.nearCopies(readings.map(\.2))
        for (later, earlier) in copies { result.copies[photos[readings[later].0].clip.id] = photos[readings[earlier].0].clip.id }
        return result
    }

    static func summary(_ result: TidyResult) -> String {
        let blurred = result.blurred.count, copies = result.copies.count
        if blurred == 0 && copies == 0 { return "Looked at \(result.looked) photos: none look blurred and none are near copies." }
        var parts: [String] = []
        if blurred > 0 { parts.append("\(blurred) look\(blurred == 1 ? "s" : "") blurred") }
        if copies > 0 { parts.append("\(copies) \(copies == 1 ? "is a near copy" : "are near copies") of another") }
        return parts.joined(separator: " and ") + ". Nothing is removed unless you remove it."
    }
}
