import Foundation
import simd

/// Registers two oriented, encoded-sRGB RGBA frames on the source analysis grid.
/// Tries the original pixel grids first. For matching aspect ratios, it can also reduce
/// the larger frame once to the smaller grid. A crop saved at another size is found last (N20).
/// Ambiguous geometry returns nil.
public enum ReferenceAlignment {
    public struct Result: Sendable {
        public let samples: [CalibrationSample]
        public let validation: [CalibrationSample]
        /// Source grid for all sample positions, validation blocks, and offsets.
        public let analysisWidth: Int
        public let analysisHeight: Int
        /// Exact for translations, rounded centre displacement for projective fits.
        /// Use referencePoint for sampling the actual correspondence.
        public let offsetX: Int
        public let offsetY: Int
        /// Structural agreement of the textured overlap, not a probability of colour accuracy.
        public let confidence: Double
        let homography: simd_double3x3?
        public var usesHomography: Bool { homography != nil }

        /// Coordinates are in analysis pixels with integral pixel centres.
        public func referencePoint(x: Double, y: Double) -> SIMD2<Double> {
            let point = SIMD2(x, y)
            if let homography { return project(homography, point) }
            return point + SIMD2(Double(offsetX), Double(offsetY))
        }
    }

    public static func estimate(
        source: [Float], width: Int, height: Int,
        reference: [Float], referenceWidth: Int, referenceHeight: Int
    ) throws -> Result? {
        try Task.checkCancellation()
        guard let a = try Frame(source, width, height),
              let b = try Frame(reference, referenceWidth, referenceHeight) else { return nil }
        if let native = try translated(a, b) { return native }
        let found = if let reduced = try a.reduced(to: b) {
            try align(reduced, b)
        } else if let reduced = try b.reduced(to: a) {
            try align(a, reduced)
        } else {
            try projective(a, b)
        }
        return try found ?? rescaled(a, b)
    }

    private static func align(_ a: Frame, _ b: Frame) throws -> Result? {
        if let translated = try translated(a, b) { return translated }
        return try projective(a, b)
    }

    private static func translated(_ a: Frame, _ b: Frame) throws -> Result? {
        guard let offset = try translation(a, b),
              let result = try validated(a, b, offset) else { return nil }
        // A translation vote can round a fractional motion to the nearest pixel.
        // Retain exact integer samples unless refinement materially improves agreement.
        if result.confidence < 0.98,
           let refined = try projective(a, b, translation: offset),
           refined.confidence > result.confidence + 0.005 {
            return refined
        }
        return result
    }

    static func validated(_ a: Frame, _ b: Frame, _ offset: SIMD2<Int>, warp: simd_double3x3? = nil) throws -> Result? {
        let width = a.width, height = a.height
        let referenceWidth = b.width, referenceHeight = b.height

        // Keep complete 16 × 16 source tiles. This also keeps the validation split independent
        // of the crop and leaves room for two-pixel differences on all four sides.
        let left = max(0, -offset.x), right = min(width, referenceWidth - offset.x)
        let top = max(0, -offset.y), bottom = min(height, referenceHeight - offset.y)
        guard (right - left) * (bottom - top) >= max(width * height, referenceWidth * referenceHeight) / 3
        else { return nil }
        var training: [SIMD2<Int>] = [], checking: [SIMD2<Int>] = []
        var total = 0, detailed = 0, matched = 0
        var quadrants = Set<Int>()
        var agreement = 0.0
        var independentDetail = 0, independentMatches = 0, visible = 0
        for y in stride(from: (top + 17) / 16 * 16, through: bottom - 18, by: 16) {
            try Task.checkCancellation()
            for x in stride(from: (left + 17) / 16 * 16, through: right - 18, by: 16) {
                total += 1
                let tile = SIMD2(x, y)
                guard let evidence = gradientAgreement(a, b, tile, offset) else { continue }
                visible += 1
                let heldOut = (x / 32 + 2 * (y / 32)) % 5 == 0
                // Flat areas such as skies can contribute colour once other tiles prove alignment.
                // Inconsistent detail, including many labels and logos, is excluded from both sets.
                if evidence.detailed {
                    detailed += 1
                    if heldOut { independentDetail += 1 }
                    guard evidence.correlation >= 0.5 else { continue }
                    matched += 1
                    if heldOut { independentMatches += 1 }
                    agreement += evidence.correlation
                    let column = (x + 8) * 2 >= left + right ? 1 : 0
                    let row = (y + 8) * 2 >= top + bottom ? 2 : 0
                    quadrants.insert(row + column)
                }
                if heldOut {
                    checking.append(tile)
                } else {
                    training.append(tile)
                }
            }
        }
        // Half of the detail is enough: people, boats, captions and lights change between two pictures of one scene, and
        // a wrong pairing agrees in far fewer places (N20).
        guard quadrants.count >= 3, matched * 10 >= total, matched * 2 >= detailed,
              !checking.isEmpty, !training.isEmpty else { return nil }
        var centreOffset = offset
        if let warp {
            guard visible * 2 >= total, independentMatches >= 2,
                  independentMatches * 2 >= independentDetail else { return nil }
            let c = SIMD2(Double(width - 1), Double(height - 1)) / 2
            centreOffset = SIMD2<Int>((project(warp, c) - c).rounded(.toNearestOrAwayFromZero))
        }
        return try Result(
            samples: collect(training, limit: 200_000, a, b, offset),
            validation: collect(checking, limit: 50_000, a, b, offset),
            analysisWidth: width, analysisHeight: height,
            offsetX: centreOffset.x, offsetY: centreOffset.y, confidence: min(1, agreement / Double(detailed)),
            homography: warp
        )
    }

    struct Frame: Sendable {
        let width: Int, height: Int
        let rgba: [Float], luma: [Float]
        let offsets: [Int]

        init?(_ pixels: [Float], _ width: Int, _ height: Int) throws {
            guard (64...1280).contains(width), (64...1280).contains(height),
                  pixels.count == width * height * 4 else { return nil }
            self.width = width
            self.height = height
            rgba = pixels
            var values = [Float](repeating: -1, count: width * height)
            for i in values.indices {
                if i.isMultiple(of: 16384) { try Task.checkCancellation() }
                let j = 4 * i
                let r = pixels[j], g = pixels[j + 1], b = pixels[j + 2], alpha = pixels[j + 3]
                guard (0...1).contains(r), (0...1).contains(g), (0...1).contains(b),
                      (0...1).contains(alpha) else { return nil }
                if alpha == 1 { values[i] = 0.2126 * r + 0.7152 * g + 0.0722 * b }
            }
            luma = values
            offsets = [1, width + 1, width, width - 1, width + 2, width * 2 + 1, width * 2 - 1, width - 2,
                       3, width * 2 + 3, width * 3, width * 2 - 3,
                       width + 4, width * 4 + 2, width * 4 - 2, width - 4]
        }

        /// Match the area average of a linear-light preview. Integer coverage avoids
        /// sampling across pixel boundaries through floating point rounding errors.
        func reduced(to other: Frame) throws -> Frame? {
            let w = other.width, h = other.height
            guard width >= w, height >= h, width > w || height > h,
                  abs(width * h - height * w) <= max(width, height) else { return nil }
            return try averaged(w, h)
        }

        func averaged(by scale: Double) throws -> Frame? {
            try averaged(Int((Double(width) * scale).rounded()), Int((Double(height) * scale).rounded()))
        }

        private func averaged(_ w: Int, _ h: Int) throws -> Frame? {
            guard min(w, h) >= 64 else { return nil }
            func linear(_ v: Double) -> Double {
                v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            func encoded(_ v: Double) -> Float {
                Float(min(1, v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055))
            }
            var output = [Float](repeating: 0, count: w * h * 4)
            for y in 0..<h {
                try Task.checkCancellation()
                let top = y * height, bottom = top + height
                columns: for x in 0..<w {
                    let left = x * width, right = left + width
                    var light = SIMD3<Double>.zero
                    for sy in (top / h)...((bottom - 1) / h) {
                        let dy = min(bottom, (sy + 1) * h) - max(top, sy * h)
                        for sx in (left / w)...((right - 1) / w) {
                            let dx = min(right, (sx + 1) * w) - max(left, sx * w)
                            let i = sy * width + sx
                            // Mixed coverage cannot provide a reliable opaque colour pair.
                            guard luma[i] >= 0 else { continue columns }
                            let v = rgb(i)
                            light += SIMD3(linear(v.x), linear(v.y), linear(v.z)) * Double(dx * dy)
                        }
                    }
                    let j = 4 * (y * w + x)
                    light /= Double(width * height)
                    output[j] = encoded(light.x)
                    output[j + 1] = encoded(light.y)
                    output[j + 2] = encoded(light.z)
                    output[j + 3] = 1
                }
            }
            return try Frame(output, w, h)
        }

        // The signs of opposing brightness differences survive most monotone tone curves.
        func descriptor(_ index: Int) -> Int? {
            guard luma[index] >= 0 else { return nil }
            var key = 0, contrast: Float = 0
            for d in offsets {
                let p = luma[index + d], q = luma[index - d]
                guard p >= 0, q >= 0 else { return nil }
                key = (key << 1) | (p > q ? 1 : 0)
                contrast = max(contrast, abs(p - q))
            }
            return contrast >= 4.0 / 255 ? key : nil
        }

        func rgb(_ index: Int) -> SIMD3<Double> {
            let j = index * 4
            return SIMD3(Double(rgba[j]), Double(rgba[j + 1]), Double(rgba[j + 2]))
        }
    }

    private static func translation(_ a: Frame, _ b: Frame) throws -> SIMD2<Int>? {
        // Keep only unique descriptors on a sparse source grid. A dense lookup on the
        // reference permits any integer shift, including shifts smaller than the grid.
        let step = Int((Double(a.width * a.height) / 19_000).squareRoot().rounded(.up))
        var sourceIndex = [Int](repeating: 0, count: 1 << 16)
        for y in stride(from: 4, to: a.height - 4, by: step) {
            try Task.checkCancellation()
            for x in stride(from: 4, to: a.width - 4, by: step) {
                let i = y * a.width + x
                guard let key = a.descriptor(i) else { continue }
                sourceIndex[key] = sourceIndex[key] == 0 ? i : -1
            }
        }
        let columns = a.width + b.width - 1
        // Each translation gets at most one vote per source grid point (under 20k).
        var votes = [UInt16](repeating: 0, count: columns * (a.height + b.height - 1))
        try Task.checkCancellation()
        let known = sourceIndex
        for row in inParallel(b.height - 8, { row in
            (4..<(b.width - 4)).compactMap { x -> Int? in
                let y = row + 4
                guard let key = b.descriptor(y * b.width + x), known[key] > 0 else { return nil }
                let i = known[key]
                return (y - i / a.width + a.height - 1) * columns + x - i % a.width + a.width - 1
            }
        }) {
            for vote in row { votes[vote] += 1 }
        }
        try Task.checkCancellation()
        var best = 0, runnerUp = 0, winner = 0
        for i in votes.indices {
            if i.isMultiple(of: 65536) { try Task.checkCancellation() }
            let value = Int(votes[i])
            if value > best {
                runnerUp = best
                best = value
                winner = i
            } else if value > runnerUp {
                runnerUp = value
            }
        }
        guard best >= 8, best >= 2 * runnerUp else { return nil }
        return SIMD2(winner % columns - a.width + 1, winner / columns - a.height + 1)
    }

    private static func gradientAgreement(
        _ a: Frame, _ b: Frame, _ tile: SIMD2<Int>, _ offset: SIMD2<Int>
    ) -> (detailed: Bool, correlation: Double)? {
        var dot = 0.0, aa = 0.0, bb = 0.0
        for y in tile.y..<(tile.y + 16) {
            for x in tile.x..<(tile.x + 16) {
                let i = y * a.width + x, j = (y + offset.y) * b.width + x + offset.x
                guard a.luma[i] >= 0, b.luma[j] >= 0,
                      a.luma[i - 2] >= 0, a.luma[i + 2] >= 0, b.luma[j - 2] >= 0, b.luma[j + 2] >= 0,
                      a.luma[i - 2 * a.width] >= 0, a.luma[i + 2 * a.width] >= 0,
                      b.luma[j - 2 * b.width] >= 0, b.luma[j + 2 * b.width] >= 0 else { return nil }
                let ax = Double(a.luma[i + 2] - a.luma[i - 2])
                let ay = Double(a.luma[i + 2 * a.width] - a.luma[i - 2 * a.width])
                let bx = Double(b.luma[j + 2] - b.luma[j - 2])
                let by = Double(b.luma[j + 2 * b.width] - b.luma[j - 2 * b.width])
                dot += ax * bx + ay * by
                aa += ax * ax + ay * ay
                bb += bx * bx + by * by
            }
        }
        // Require about six code values of RMS contrast at eight-bit precision.
        let detailed = max(aa, bb) >= 256 * (6.0 / 255) * (6.0 / 255)
        return (detailed, dot / max(1e-12, (aa * bb).squareRoot()))
    }

    private static func collect(
        _ tiles: [SIMD2<Int>], limit: Int, _ a: Frame, _ b: Frame, _ offset: SIMD2<Int>
    ) throws -> [CalibrationSample] {
        let quota = min(256, limit / tiles.count)
        var samples = [CalibrationSample]()
        samples.reserveCapacity(quota * tiles.count)
        for (n, tile) in tiles.enumerated() {
            if n.isMultiple(of: 64) { try Task.checkCancellation() }
            for k in 0..<quota {
                // An odd stride permutes the 256 positions without duplicates. Rotate the
                // start for each tile to avoid locking to a fixed sub-pixel sampling grid.
                let p = (k * 139 + n * 53) % 256
                let x = tile.x + p % 16, y = tile.y + p / 16
                samples.append(CalibrationSample(
                    source: a.rgb(y * a.width + x), target: b.rgb((y + offset.y) * b.width + x + offset.x),
                    x: x, y: y
                ))
            }
        }
        return samples
    }
}
