import CoreGraphics
import Foundation
import simd
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

/// Even Out in the Overview (N25): the selected photos look right, and the rest of their scene groups move towards them
/// in exposure, warmth and tint. It stays a preview on the tiles until Keep.
struct EvenOutProposal {
    /// The proposed grade of each photo that moves, and the version it was made from.
    var recipes: [UUID: RecipeV1]
    var bases: [UUID: UUID]
    var fixed: Set<UUID>
    /// Photos left out, such as videos and ones whose original is missing.
    var skipped: [String]
    /// Photos that share nothing visible with their neighbours, so Even Out can't tell their light from their subject.
    var unmatched: [String]
}

enum EvenOutMeasure {
    /// The size photos are measured at.
    static let edge = 192
    /// The steps used to measure how each line answers its control.
    static let steps = SIMD3(0.3, 0.15, 0.15)
    /// Each photo is compared with the photos up to this many places away in its group.
    static let near = 4
    /// Matched pixels must cover at least this share of a photo.
    static let minimumOverlap = 0.15

    /// A graded photo at measuring size.
    struct Look: @unchecked Sendable {
        let width: Int
        let height: Int
        /// Each pixel's place on the three lines, nil where it is too dark or too bright to read.
        let lines: [SIMD3<Double>?]
        /// The lines averaged over 5 by 5 pixels, so photos lined up a pixel or two apart still agree at edges.
        let smooth: [SIMD3<Double>?]
        /// Log₂ brightness, for lining the photo up with another.
        let plane: PhotoAlign.Plane
        /// How far each line moves for one unit of its control, on this photo with its grade.
        let response: SIMD3<Double>
    }

    /// A pixel's place on the brightness, warm–cool and green–magenta lines, in the units of exposure, warmth and tint.
    /// Exposure multiplies every channel by 2^EV, warmth red by 2^(w/4) and blue by 2^(−w/4), and tint green by 2^(t/4)
    /// and red and blue by 2^(−t/8), so each control slides a pixel along its own line by exactly its amount.
    static func lines(_ rgb: SIMD3<Double>) -> SIMD3<Double>? {
        guard rgb.min() > 0.002, rgb.max() < 0.98 else { return nil }
        let r = log2(rgb.x), g = log2(rgb.y), b = log2(rgb.z)
        let y = log2(0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z)
        return SIMD3(y, (r - b) / 0.5, (g - (r + b) / 2) / 0.375)
    }

    nonisolated static func linear(_ rgba: [Float]) -> [SIMD3<Double>] {
        stride(from: 0, to: rgba.count - 3, by: 4).map {
            SIMD3(OverviewColour.linear(Double(rgba[$0])), OverviewColour.linear(Double(rgba[$0 + 1])), OverviewColour.linear(Double(rgba[$0 + 2])))
        }
    }

    nonisolated static func look(_ image: StillImage, grade: PhotoGrade, ops: OpsV1, renderer: ColorRenderer) throws -> Look {
        let rgba = try grade.render(image, renderer: renderer, ops: ops)
        let lines = linear(rgba).map(Self.lines)
        var response = SIMD3<Double>(repeating: 1)
        for control in 0..<3 {
            var moved = ops
            switch control {
            case 0: moved.exposureEV += moved.exposureEV > 3.5 ? -steps.x : steps.x
            case 1: moved.warmth += moved.warmth > 0.8 ? -steps.y : steps.y
            default: moved.tint += moved.tint > 0.8 ? -steps.z : steps.z
            }
            let step = [moved.exposureEV - ops.exposureEV, moved.warmth - ops.warmth, moved.tint - ops.tint][control]
            let after = linear(try grade.render(image, renderer: renderer, ops: moved)).map(Self.lines)
            let differences = zip(lines, after).compactMap { pair -> Double? in
                guard let before = pair.0, let after = pair.1 else { return nil }
                return (after[control] - before[control]) / step
            }
            // A grade with more contrast or colour moves a line further; a photo with nothing readable keeps 1.
            if differences.count > 50 { response[control] = max(0.2, EvenOut.median(differences)) }
        }
        return look(lines: lines, width: image.width, height: image.height, response: response)
    }

    nonisolated static func look(lines: [SIMD3<Double>?], width: Int, height: Int, response: SIMD3<Double> = SIMD3(repeating: 1)) -> Look {
        Look(width: width, height: height, lines: lines, smooth: smoothed(lines, width: width, height: height),
             plane: PhotoAlign.plane(lines, width: width, height: height), response: response)
    }

    /// Matched pixels must agree on the brightness gap within this spread, in EV, or the match is not trusted.
    static let agreement = 0.25

    /// Each line averaged over the readable pixels of the 5 by 5 square around it; nil where fewer than half are readable.
    nonisolated static func smoothed(_ lines: [SIMD3<Double>?], width: Int, height: Int) -> [SIMD3<Double>?] {
        var result = [SIMD3<Double>?](repeating: nil, count: lines.count)
        for y in 0..<height {
            for x in 0..<width {
                var sum = SIMD3<Double>.zero, count = 0
                for dy in -2...2 {
                    let row = y + dy
                    guard row >= 0, row < height else { continue }
                    for dx in -2...2 {
                        let column = x + dx
                        guard column >= 0, column < width, let value = lines[row * width + column] else { continue }
                        sum += value
                        count += 1
                    }
                }
                if count >= 13, lines[y * width + x] != nil { result[y * width + x] = sum / Double(count) }
            }
        }
        return result
    }

    /// Where the first photo is relative to the second on each line, from the pixels that show the same things in both.
    /// Nil when they share too little, or when no placement makes their pixels agree.
    nonisolated static func pair(_ first: Look, _ second: Look) -> SIMD3<Double>? {
        match(first, second).best?.gap
    }

    struct Match {
        let placement: PhotoAlign.Placement
        let gap: SIMD3<Double>
        let spread: Double
        let count: Int
    }

    /// The best placements `PhotoAlign` finds, measured, and the one kept: enough matched pixels that agree best.
    nonisolated static func match(_ first: Look, _ second: Look) -> (best: Match?, tried: [Match]) {
        let tried = PhotoAlign.align(first.plane, second.plane, minimumOverlap: minimumOverlap).compactMap { measure(first, second, at: $0) }
        let enough = minimumOverlap * Double(first.width * first.height)
        let best = tried.filter { Double($0.count) >= enough && $0.spread < agreement }.min { $0.spread < $1.spread }
        return (best, tried)
    }

    /// What the matched pixels of the two photos say at one placement.
    nonisolated static func measure(_ first: Look, _ second: Look, at placement: PhotoAlign.Placement) -> Match? {
        var gaps: [[Double]] = [[], [], []]
        for y in 0..<first.height {
            for x in 0..<first.width {
                guard let here = first.smooth[y * first.width + x] else { continue }
                let point = (SIMD2(Double(x), Double(y)) - placement.shift + 0.5) / placement.zoom - 0.5
                guard let there = sample(second, at: point) else { continue }
                for axis in 0..<3 { gaps[axis].append(here[axis] - there[axis]) }
            }
        }
        guard gaps[0].count >= 200 else { return nil }
        let gap = SIMD3(EvenOut.median(gaps[0]), EvenOut.median(gaps[1]), EvenOut.median(gaps[2]))
        // Pixels of the same things agree on how far apart the photos are; a wrong placement scatters them.
        let spread = EvenOut.spread(gaps[0].map { $0 - gap.x })
        return Match(placement: placement, gap: gap, spread: spread, count: gaps[0].count)
    }

    /// The smoothed lines at a point, from the four nearest pixels, nil if any is unreadable or outside.
    nonisolated static func sample(_ look: Look, at point: SIMD2<Double>) -> SIMD3<Double>? {
        let x0 = Int(point.x.rounded(.down)), y0 = Int(point.y.rounded(.down))
        guard x0 >= 0, y0 >= 0, x0 + 1 < look.width, y0 + 1 < look.height else { return nil }
        let fx = point.x - Double(x0), fy = point.y - Double(y0)
        guard let a = look.smooth[y0 * look.width + x0], let b = look.smooth[y0 * look.width + x0 + 1],
              let c = look.smooth[(y0 + 1) * look.width + x0], let d = look.smooth[(y0 + 1) * look.width + x0 + 1] else { return nil }
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    }

    /// Adds a change to the controls, kept inside their ranges.
    static func apply(_ change: SIMD3<Double>, to ops: OpsV1) -> OpsV1 {
        var next = ops
        next.exposureEV = min(4, max(-4, ops.exposureEV + change.x))
        next.warmth = min(1, max(-1, ops.warmth + change.y))
        next.tint = min(1, max(-1, ops.tint + change.z))
        return next
    }

    /// The changes for one group, in its order: pairs of neighbours, then the solver. Changes are in control units.
    nonisolated static func changes(_ looks: [Look], fixed: [Bool], settings: EvenOut.Settings = EvenOut.Settings()) -> (changes: [SIMD3<Double>], matched: [Bool]) {
        var pairs: [EvenOut.Pair] = []
        let lock = NSLock()
        let jobs = looks.indices.flatMap { i in ((i + 1)..<min(looks.count, i + near + 1)).map { (i, $0) } }
        DispatchQueue.concurrentPerform(iterations: jobs.count) { index in
            let (i, j) = jobs[index]
            guard let gap = pair(looks[i], looks[j]) else { return }
            lock.lock()
            pairs.append(EvenOut.Pair(first: i, second: j, gap: gap))
            lock.unlock()
        }
        pairs.sort { ($0.first, $0.second) < ($1.first, $1.second) }
        var matched = [Bool](repeating: false, count: looks.count)
        for pair in pairs { matched[pair.first] = true; matched[pair.second] = true }
        // The fit works on what is seen; each photo's change goes back to its own controls through its response.
        let seen = EvenOut.changes(count: looks.count, pairs: pairs, fixed: fixed, settings: settings)
        return (zip(seen, looks).map { $0 / $1.response }, matched)
    }

    /// Measures every photo of each group, finds the changes and makes the proposed grades.
    nonisolated static func propose(_ items: [(clip: ClipRecord, asset: AssetRecord, fixed: Bool, group: Int)],
                                    library: Studio.SourceLibrary) async throws -> EvenOutProposal {
        struct Measured: @unchecked Sendable {
            let clip: ClipRecord
            let name: String
            let fixed: Bool
            let group: Int
            let grade: PhotoGrade
            let look: Look
        }
        var skipped: [String] = []
        var measured: [Measured] = []
        try await withThrowingTaskGroup(of: (Int, Measured?, String?).self) { group in
            let width = max(1, ProcessInfo.processInfo.activeProcessorCount - 2)
            var next = 0, results: [(Int, Measured?, String?)] = []
            func add() {
                guard next < items.count else { return }
                let index = next, item = items[next]
                next += 1
                group.addTask {
                    guard item.asset.mediaKind == .still else { return (index, nil, item.asset.name) }
                    do {
                        let renderer = try ColorRenderer(backend: .cpu)
                        let image = try library.readStillPreview(item.asset, maxEdge: edge, reduced: true)
                        let grade = try PhotoGrade(item.clip, library: library)
                        let look = try look(image, grade: grade, ops: grade.recipe.globalOps, renderer: renderer)
                        return (index, Measured(clip: item.clip, name: item.asset.name, fixed: item.fixed, group: item.group,
                                                grade: grade, look: look), nil)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        return (index, nil, item.asset.name)
                    }
                }
            }
            for _ in 0..<width { add() }
            while let result = try await group.next() {
                results.append(result)
                add()
            }
            for (_, item, name) in results.sorted(by: { $0.0 < $1.0 }) {
                if let item { measured.append(item) } else if let name { skipped.append(name) }
            }
        }
        try Task.checkCancellation()
        var recipes: [UUID: RecipeV1] = [:], bases: [UUID: UUID] = [:], unmatched: [String] = []
        for number in Set(measured.map(\.group)).sorted() {
            let members = measured.filter { $0.group == number }
            let result = changes(members.map(\.look), fixed: members.map(\.fixed))
            try Task.checkCancellation()
            for (index, item) in members.enumerated() where !item.fixed {
                if !result.matched[index] { unmatched.append(item.name) }
                let change = result.changes[index]
                guard simd_length(change) > 0.005 else { continue }
                var recipe = item.grade.recipe
                recipe.globalOps = apply(change, to: recipe.globalOps)
                try recipe.validated()
                recipes[item.clip.id] = recipe
                bases[item.clip.id] = item.clip.workingGradeID
            }
        }
        return EvenOutProposal(recipes: recipes, bases: bases, fixed: Set(measured.filter(\.fixed).map(\.clip.id)),
                               skipped: skipped, unmatched: unmatched)
    }
}

extension Studio {
    /// Each changed photo gets a new version named Even Out, made from the version the proposal was made from.
    /// A photo changed since then is left as it is and named.
    func keepEvenOut(_ proposal: EvenOutProposal) -> (kept: Int, changed: [String]) {
        keepProposals(proposal.recipes, bases: proposal.bases, label: "Even Out") { kept in
            "Evened out \(kept) photo\(kept == 1 ? "" : "s"). Undo works photo by photo."
        }
    }
}
