import Foundation

/// Finds photos that look blurred and photos that are near copies of another, as suggestions only (N27).
///
/// Blur is N21's measure: how much a sharp edge weakens when blurred again (Zhuo and Sim, 2011), on the photo's
/// strongest edges, so a soft background or a dark night photo doesn't count as blurred. Near copies compare small
/// grey pictures after removing their average and contrast, so a brighter or darker copy still matches, and also
/// compare each with the other's middle, so a slightly cropped copy matches too.
public enum TidyUp {
    /// Blur, as a Gaussian's sigma in pixels at 1,600 pixels on the long side, above which a photo looks blurred.
    public static let blurLimit = 1.6
    /// How alike two pictures must be, from −1 to 1, to count as near copies.
    public static let copyLimit = 0.95
    static let side = 24

    public struct Fingerprint: Sendable, Equatable {
        /// The whole picture, `side` × `side`, with zero mean and unit length.
        let whole: [Float]
        /// Nine windows of nineteen twentieths of it, at the corners, the edges and the middle, the same way.
        let windows: [[Float]]
    }

    public static func fingerprint(_ rgba: [Float], width: Int, height: Int) -> Fingerprint {
        let keep = 0.95
        var windows: [[Float]] = []
        for y in [0.0, 0.5, 1.0] {
            for x in [0.0, 0.5, 1.0] { windows.append(thumbnail(rgba, width, height, keep: keep, x: x, y: y)) }
        }
        return Fingerprint(whole: thumbnail(rgba, width, height, keep: 1, x: 0.5, y: 0.5), windows: windows)
    }

    /// From −1 to 1; near copies score close to 1. A crop of one matches a window of the other.
    public static func likeness(_ a: Fingerprint, _ b: Fingerprint) -> Double {
        var best = dot(a.whole, b.whole)
        for window in a.windows { best = max(best, dot(window, b.whole)) }
        for window in b.windows { best = max(best, dot(a.whole, window)) }
        return best
    }

    /// Photos that are near copies of each other form a set. In each set the one `better` puts first is kept, and every
    /// other one is returned with the index of the one kept. Without `better`, the earliest in the list is kept.
    public static func nearCopies(_ prints: [Fingerprint], better: ((Int, Int) -> Bool)? = nil) -> [Int: Int] {
        var parent = Array(prints.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        for later in prints.indices {
            for earlier in 0..<later where likeness(prints[earlier], prints[later]) >= copyLimit {
                parent[root(later)] = root(earlier)
            }
        }
        var copies: [Int: Int] = [:]
        for members in Dictionary(grouping: prints.indices, by: root).values where members.count > 1 {
            let kept = members.sorted { better?($0, $1) ?? ($0 < $1) }[0]
            for member in members where member != kept { copies[member] = kept }
        }
        return copies
    }

    private static func dot(_ a: [Float], _ b: [Float]) -> Double {
        var sum: Float = 0
        for i in 0..<min(a.count, b.count) { sum += a[i] * b[i] }
        return Double(sum)
    }

    /// Area-averaged brightness of `keep` of the picture placed at (x, y) from 0 to 1, softened a little, with zero mean
    /// and unit length.
    private static func thumbnail(_ rgba: [Float], _ width: Int, _ height: Int, keep: Double, x: Double, y: Double) -> [Float] {
        let cropW = Double(width) * keep, cropH = Double(height) * keep
        let left = (Double(width) - cropW) * x, top = (Double(height) - cropH) * y
        var sums = [Double](repeating: 0, count: side * side), counts = [Double](repeating: 0, count: side * side)
        for y in Int(top)..<min(height, Int((top + cropH).rounded(.up))) {
            let cell = min(side - 1, max(0, Int((Double(y) - top) / cropH * Double(side))))
            let row = y * width
            for x in Int(left)..<min(width, Int((left + cropW).rounded(.up))) {
                let column = min(side - 1, max(0, Int((Double(x) - left) / cropW * Double(side))))
                let i = 4 * (row + x)
                sums[cell * side + column] += Double(0.2126 * rgba[i] + 0.7152 * rgba[i + 1] + 0.0722 * rgba[i + 2])
                counts[cell * side + column] += 1
            }
        }
        var grey = zip(sums, counts).map { $1 > 0 ? $0 / $1 : 0 }
        // A 3 × 3 average, so a shift of part of a cell barely matters.
        var soft = grey
        for y in 0..<side {
            for x in 0..<side {
                var total = 0.0, n = 0.0
                for dy in -1...1 { for dx in -1...1 {
                    let yy = y + dy, xx = x + dx
                    if yy >= 0, yy < side, xx >= 0, xx < side { total += grey[yy * side + xx]; n += 1 }
                } }
                soft[y * side + x] = total / n
            }
        }
        grey = soft
        let mean = grey.reduce(0, +) / Double(grey.count)
        let centred = grey.map { $0 - mean }
        let length = centred.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return centred.map { Float(length > 1e-9 ? $0 / length : 0) }
    }
}
