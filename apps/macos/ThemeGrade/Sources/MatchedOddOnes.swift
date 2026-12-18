import CoreGraphics
import Foundation
import ThemeGradeCore

/// The Overview's "Doesn't fit its group" from pixels that show the same things in neighbouring photos (N25), so a red
/// coat doesn't make a photo look too warm. Photos that share nothing with their neighbours, and videos, keep the
/// colour rule of `OverviewGroups.oddOnes`.
enum MatchedOddOnes {
    /// How far from the rest of its group a photo may be on each line, in EV, warmth and tint.
    static let threshold = SIMD3(0.25, 0.15, 0.15)

    struct Photo: @unchecked Sendable {
        let id: UUID
        /// The tile's key, which changes whenever the tile does.
        let key: String
        let picture: CGImage
    }

    /// Two photos in media order, the earlier first.
    struct Link: Hashable, Sendable {
        let first: UUID
        let second: UUID
    }

    struct Result: Sendable {
        var odd: Set<UUID> = []
        /// Photos that pairs reached, whose mark comes from matched pixels.
        var measured: Set<UUID> = []
        /// What each pair of tiles gave, by their keys, to reuse next time.
        var pairs: [String: SIMD3<Double>?] = [:]
        /// Photos that show the same things, and how far apart their light is.
        var links: [Link: SIMD3<Double>] = [:]
    }

    /// The marks to show: matched pixels where they reach, the colour rule elsewhere.
    static func marks(groups: [[UUID]], colours: [UUID: SIMD3<Double>], matched: Result?) -> Set<UUID> {
        let byColour = OverviewGroups.oddOnes(groups, colours: colours)
        guard let matched else { return byColour }
        return matched.odd.union(byColour.subtracting(matched.measured))
    }

    /// A tile's picture at measuring size.
    nonisolated static func look(_ picture: CGImage) -> EvenOutMeasure.Look? {
        let scale = min(1, Double(EvenOutMeasure.edge) / Double(max(picture.width, picture.height)))
        let width = max(16, Int((Double(picture.width) * scale).rounded())), height = max(16, Int((Double(picture.height) * scale).rounded()))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let lines = (0..<(width * height)).map { i -> SIMD3<Double>? in
            EvenOutMeasure.lines(SIMD3(OverviewColour.linear(Double(bytes[4 * i]) / 255), OverviewColour.linear(Double(bytes[4 * i + 1]) / 255),
                                       OverviewColour.linear(Double(bytes[4 * i + 2]) / 255)))
        }
        return EvenOutMeasure.look(lines: lines, width: width, height: height)
    }

    /// Pairs each photo with the next four in media order, joins neighbouring colour groups that show the same things,
    /// and marks the photos far from the rest of their joined group. Pairs in `known` aren't measured again.
    nonisolated static func measure(_ photos: [Photo], groups: [[UUID]], known: [String: SIMD3<Double>?]) -> Result {
        var result = Result()
        let lock = NSLock()
        var jobs: [(first: Int, second: Int, key: String)] = [], gaps: [String: SIMD3<Double>?] = [:]
        for i in photos.indices {
            for j in (i + 1)..<min(photos.count, i + EvenOutMeasure.near + 1) {
                let key = photos[i].key + "|" + photos[j].key
                if let found = known[key] { gaps[key] = found } else { jobs.append((i, j, key)) }
            }
        }
        let needed = Array(Set(jobs.flatMap { [$0.first, $0.second] })).sorted()
        var looks: [Int: EvenOutMeasure.Look] = [:]
        DispatchQueue.concurrentPerform(iterations: needed.count) { k in
            guard let look = look(photos[needed[k]].picture) else { return }
            lock.lock(); looks[needed[k]] = look; lock.unlock()
        }
        let ready = looks
        DispatchQueue.concurrentPerform(iterations: jobs.count) { k in
            let job = jobs[k]
            let gap = ready[job.first].flatMap { a in ready[job.second].flatMap { EvenOutMeasure.pair(a, $0) } }
            lock.lock(); gaps[job.key] = .some(gap); lock.unlock()
        }
        for i in photos.indices {
            for j in (i + 1)..<min(photos.count, i + EvenOutMeasure.near + 1) {
                let key = photos[i].key + "|" + photos[j].key
                result.pairs[key] = gaps[key] ?? .none
                if case let .some(.some(gap)) = gaps[key] { result.links[Link(first: photos[i].id, second: photos[j].id)] = gap }
            }
        }
        for group in OverviewGroups.merged(groups, links: Set(result.links.keys)) {
            let members = group.filter { id in photos.contains { $0.id == id } }
            guard members.count >= 4 else { continue }
            let index = Dictionary(uniqueKeysWithValues: members.enumerated().map { ($1, $0) })
            var pairs: [EvenOut.Pair] = []
            for (link, gap) in result.links {
                guard let a = index[link.first], let b = index[link.second] else { continue }
                pairs.append(EvenOut.Pair(first: a, second: b, gap: gap))
                result.measured.formUnion([link.first, link.second])
            }
            pairs.sort { ($0.first, $0.second) < ($1.first, $1.second) }
            for (i, odd) in EvenOut.outliers(count: members.count, pairs: pairs, threshold: threshold).enumerated() where odd {
                result.odd.insert(members[i])
            }
        }
        return result
    }
}
