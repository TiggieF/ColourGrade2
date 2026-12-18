import Dispatch
import Foundation
import ThemeGradeContracts

/// Noise reduction and added effects for a photo (N33). All of it works on RGBA floats of encoded values from 0 to 1.
/// Sizes are measured against the picture's longest edge, so a preview and its export look alike.
public enum PhotoFinish {
    // MARK: - Noise reduction

    /// The typical noise on brightness, from the Laplacian-like filter of Immerkær (1996), on every other row.
    public static func noiseLevel(_ rgba: [Float], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3 else { return 0 }
        @inline(__always) func luma(_ x: Int, _ y: Int) -> Double {
            let i = 4 * (y * width + x)
            return 0.2126 * Double(rgba[i]) + 0.7152 * Double(rgba[i + 1]) + 0.0722 * Double(rgba[i + 2])
        }
        var total = 0.0, rows = 0
        for y in stride(from: 1, to: height - 1, by: 2) {
            rows += 1
            for x in 1..<(width - 1) {
                let value = luma(x - 1, y - 1) - 2 * luma(x, y - 1) + luma(x + 1, y - 1)
                    - 2 * luma(x - 1, y) + 4 * luma(x, y) - 2 * luma(x + 1, y)
                    + luma(x - 1, y + 1) - 2 * luma(x, y + 1) + luma(x + 1, y + 1)
                total += abs(value)
            }
        }
        return (Double.pi / 2).squareRoot() * total / (6 * Double(width - 2) * Double(rows))
    }

    /// An edge-keeping average (a bilateral filter on brightness and colour together), set from the measured noise.
    /// Strength 0 returns the pixels unchanged.
    public static func reduceNoise(_ rgba: [Float], width: Int, height: Int, strength: Double) -> [Float] {
        guard strength > 0, width > 2, height > 2 else { return rgba }
        let sigma = noiseLevel(rgba, width: width, height: height)
        guard sigma > 1e-4 else { return rgba }
        let radius = 2 + Int((2 * strength).rounded())
        let spatial = 0.8 + 1.2 * strength
        let range = sigma * (2.3 + 2 * strength)
        // Brightness and the two colour differences, so one weight serves all three channels.
        var ycc = [Float](repeating: 0, count: width * height * 3)
        for p in 0..<(width * height) {
            let r = rgba[4 * p], g = rgba[4 * p + 1], b = rgba[4 * p + 2]
            let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
            ycc[3 * p] = y
            ycc[3 * p + 1] = (b - y) / 1.8556
            ycc[3 * p + 2] = (r - y) / 1.5748
        }
        var offsets: [(dx: Int, dy: Int, weight: Float)] = []
        for dy in -radius...radius {
            for dx in -radius...radius where dx * dx + dy * dy <= radius * radius {
                offsets.append((dx, dy, Float(exp(-Double(dx * dx + dy * dy) / (2 * spatial * spatial)))))
            }
        }
        // exp(−d² / 2σ²) from a table of d² in steps of σ² / 64, up to 18σ² where it is below 0.0002.
        let steps = 64.0, limit = 18.0
        let table = (0...Int(steps * limit)).map { Float(exp(-Double($0) / steps / 2)) }
        let toStep = Float(steps / (range * range))
        let last = Float(table.count - 1)
        var output = rgba
        let bands = max(1, min(height, ProcessInfo.processInfo.activeProcessorCount * 4))
        ycc.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target in
                let out = UnsafeSendable(target.baseAddress!)
                let src = UnsafeSendable(UnsafeMutablePointer(mutating: source.baseAddress!))
                DispatchQueue.concurrentPerform(iterations: bands) { band in
                    let ycc = src.pointer, result = out.pointer
                    for y in (band * height / bands)..<((band + 1) * height / bands) {
                        for x in 0..<width {
                            let c = 3 * (y * width + x)
                            let y0 = ycc[c], b0 = ycc[c + 1], r0 = ycc[c + 2]
                            var total: Float = 0, sy: Float = 0, sb: Float = 0, sr: Float = 0
                            for offset in offsets {
                                let xx = min(width - 1, max(0, x + offset.dx)), yy = min(height - 1, max(0, y + offset.dy))
                                let n = 3 * (yy * width + xx)
                                let dy = ycc[n] - y0, db = ycc[n + 1] - b0, dr = ycc[n + 2] - r0
                                let step = min(last, (dy * dy + db * db + dr * dr) * toStep)
                                let weight = offset.weight * table[Int(step)]
                                total += weight
                                sy += weight * ycc[n]
                                sb += weight * ycc[n + 1]
                                sr += weight * ycc[n + 2]
                            }
                            let fy = sy / total, fb = sb / total, fr = sr / total
                            let i = 4 * (y * width + x)
                            let red = fr * 1.5748 + fy, blue = fb * 1.8556 + fy
                            result[i] = red
                            result[i + 1] = (fy - 0.2126 * red - 0.0722 * blue) / 0.7152
                            result[i + 2] = blue
                        }
                    }
                }
            }
        }
        return output
    }

    /// What noise reduction took away, on grey: 0.5 where nothing changed, four times the difference elsewhere.
    public static func removed(before: [Float], after: [Float]) -> [Float] {
        var result = [Float](repeating: 1, count: before.count)
        for i in stride(from: 0, to: before.count, by: 4) {
            for c in 0..<3 { result[i + c] = min(1, max(0, 0.5 + 4 * (before[i + c] - after[i + c]))) }
        }
        return result
    }

    // MARK: - Added effects

    /// Glow, soft highlights and grain, added after the colours. `seed` makes the grain the same each time.
    public static func addEffects(_ rgba: [Float], width: Int, height: Int, finish: FinishV1, seed: UInt64) -> [Float] {
        guard finish.addsEffects, width > 0, height > 0 else { return rgba }
        var pixels = rgba
        if finish.soft > 0 { softenHighlights(&pixels, amount: finish.soft) }
        if finish.glow > 0 { addGlow(&pixels, width: width, height: height, amount: finish.glow) }
        if finish.grain > 0 { addGrain(&pixels, width: width, height: height, amount: finish.grain, size: finish.grainSize, seed: seed) }
        return pixels
    }

    /// Bends the top of the range down smoothly: unchanged below 0.6, white comes down by up to 8%.
    static func softenHighlights(_ pixels: inout [Float], amount: Double) {
        let knee: Float = 0.6, bend = Float(0.2 * amount)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            for c in 0..<3 where pixels[i + c] > knee {
                let u = min(1, (pixels[i + c] - knee) / (1 - knee))
                pixels[i + c] = knee + (1 - knee) * (u - bend * u * u)
            }
        }
    }

    /// The glow threshold: only pixels brighter than this give off light.
    public static let glowThreshold: Float = 0.72

    /// Light from the brightest parts, spread over about 1.2% of the longest edge and added as a screen, so it never darkens.
    static func addGlow(_ pixels: inout [Float], width: Int, height: Int, amount: Double) {
        let count = width * height
        var light = [Float](repeating: 0, count: count * 3)
        var any = false
        for p in 0..<count {
            let r = pixels[4 * p], g = pixels[4 * p + 1], b = pixels[4 * p + 2]
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            guard luma > glowThreshold else { continue }
            let share = (luma - glowThreshold) / (1 - glowThreshold)
            light[3 * p] = r * share
            light[3 * p + 1] = g * share
            light[3 * p + 2] = b * share
            any = true
        }
        guard any else { return }
        let radius = max(1, Int((0.012 * Double(max(width, height))).rounded()))
        for _ in 0..<3 { boxBlur(&light, width: width, height: height, channels: 3, radius: radius) }
        let gain = Float(1.6 * amount)
        for p in 0..<count {
            for c in 0..<3 {
                let added = min(1, gain * light[3 * p + c])
                // Running sums leave crumbs far from any light; below a hundred-thousandth is no light.
                guard added > 1e-5 else { continue }
                let i = 4 * p + c
                pixels[i] += added * (1 - pixels[i])
            }
        }
    }

    /// Fine brightness grain, strongest in the mid-tones. A pixel larger than a grain shows the average of the grains
    /// it covers, so a preview shows what the export shows at the same size.
    static func addGrain(_ pixels: inout [Float], width: Int, height: Int, amount: Double, size: Double, seed: UInt64) {
        let edge = Double(max(width, height))
        let cells = 2600 - 1800 * size
        let perPixel = cells / edge
        let strength = Float(0.05 * amount)
        if perPixel <= 1 {
            // Each grain covers a pixel or more: values between grain centres are blended.
            let scale = cells / edge
            for y in 0..<height {
                let gy = (Double(y) + 0.5) * scale - 0.5
                let y0 = Int(floor(gy)), ty = Float(gy - floor(gy))
                for x in 0..<width {
                    let gx = (Double(x) + 0.5) * scale - 0.5
                    let x0 = Int(floor(gx)), tx = Float(gx - floor(gx))
                    let top = (1 - tx) * cell(x0, y0, seed) + tx * cell(x0 + 1, y0, seed)
                    let bottom = (1 - tx) * cell(x0, y0 + 1, seed) + tx * cell(x0 + 1, y0 + 1, seed)
                    apply(&pixels, 4 * (y * width + x), ((1 - ty) * top + ty * bottom) * strength)
                }
            }
        } else {
            // Several grains in a pixel: their average, which is smaller the more there are.
            let shrink = Float(0.667 / max(1, perPixel * 0.85))
            for y in 0..<height {
                for x in 0..<width {
                    apply(&pixels, 4 * (y * width + x), cell(x, y, seed &+ UInt64(width)) * shrink * strength)
                }
            }
        }
    }

    @inline(__always)
    private static func apply(_ pixels: inout [Float], _ i: Int, _ grain: Float) {
        let luma = 0.2126 * pixels[i] + 0.7152 * pixels[i + 1] + 0.0722 * pixels[i + 2]
        let weight = 0.35 + 2.6 * luma * (1 - luma)
        for c in 0..<3 { pixels[i + c] = min(1, max(0, pixels[i + c] + grain * weight)) }
    }

    /// A repeatable value with mean 0 and spread about 1 for one grain.
    @inline(__always)
    static func cell(_ x: Int, _ y: Int, _ seed: UInt64) -> Float {
        var h = seed &+ UInt64(bitPattern: Int64(x)) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(bitPattern: Int64(y)) &* 0xC2B2_AE3D_27D4_EB4F
        h ^= h >> 33; h &*= 0xFF51_AFD7_ED55_8CCD; h ^= h >> 33; h &*= 0xC4CE_B9FE_1A85_EC53; h ^= h >> 33
        let a = Float(h & 0xFFFF) / 65535, b = Float((h >> 16) & 0xFFFF) / 65535
        // The sum of two even spreads, centred: spread √(2/12) ≈ 0.41, so scaled to about 1.
        return (a + b - 1) * 2.45
    }

    /// A seed for the grain from a photo's checksum.
    public static func seed(_ digest: String) -> UInt64 {
        digest.utf8.reduce(1_469_598_103_934_665_603) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    /// A running-sum box blur along rows, then columns.
    static func boxBlur(_ values: inout [Float], width: Int, height: Int, channels: Int, radius: Int) {
        var line = [Float](repeating: 0, count: max(width, height) * channels)
        let norm = 1 / Float(2 * radius + 1)
        for y in 0..<height {
            for c in 0..<channels {
                var sum: Float = 0
                for k in -radius...radius { sum += values[(y * width + min(width - 1, max(0, k))) * channels + c] }
                for x in 0..<width {
                    line[x * channels + c] = sum * norm
                    sum += values[(y * width + min(width - 1, x + radius + 1)) * channels + c]
                    sum -= values[(y * width + max(0, x - radius)) * channels + c]
                }
            }
            for x in 0..<width { for c in 0..<channels { values[(y * width + x) * channels + c] = line[x * channels + c] } }
        }
        for x in 0..<width {
            for c in 0..<channels {
                var sum: Float = 0
                for k in -radius...radius { sum += values[(min(height - 1, max(0, k)) * width + x) * channels + c] }
                for y in 0..<height {
                    line[y * channels + c] = sum * norm
                    sum += values[(min(height - 1, y + radius + 1) * width + x) * channels + c]
                    sum -= values[(max(0, y - radius) * width + x) * channels + c]
                }
            }
            for y in 0..<height { for c in 0..<channels { values[(y * width + x) * channels + c] = line[y * channels + c] } }
        }
    }
}

/// A pointer handed to concurrent bands that each write their own rows.
struct UnsafeSendable<T>: @unchecked Sendable {
    let pointer: UnsafeMutablePointer<T>
    init(_ pointer: UnsafeMutablePointer<T>) { self.pointer = pointer }
}

/// Crop, straighten and size for posting (N33).
public enum PhotoFrame {
    /// The crop in the photo's pixels: its middle, size and turn. Every corner lies inside the photo.
    public struct Crop: Equatable, Sendable {
        public let centreX: Double
        public let centreY: Double
        public let width: Double
        public let height: Double
        /// Radians, anticlockwise.
        public let angle: Double

        /// The corners in the photo's pixels, clockwise from the top left.
        public var corners: [(x: Double, y: Double)] {
            let c = cos(angle), s = sin(angle)
            return [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)].map { u, v in
                let dx = u * width, dy = v * height
                return (centreX + dx * c + dy * s, centreY - dx * s + dy * c)
            }
        }
    }

    /// Where a frame falls on a photo of this size.
    public static func crop(width: Int, height: Int, frame: FrameV1) -> Crop {
        let w = Double(width), h = Double(height)
        let angle = frame.angle * .pi / 180
        let aspect = frame.aspectWidth > 0 ? Double(frame.aspectWidth) / Double(frame.aspectHeight) : w / h
        // The largest rectangle of this shape, turned by the angle, that fits in the photo around its middle.
        let c = abs(cos(angle)), s = abs(sin(angle))
        let fit = min(w / (aspect * c + s), h / (aspect * s + c))
        let ch = fit * frame.scale, cw = ch * aspect
        let wanted = (x: frame.centreX * w, y: frame.centreY * h)
        // Move the middle toward the photo's middle until every corner is inside.
        var t = 1.0, low = 0.0
        func inside(_ t: Double) -> Bool {
            let candidate = Crop(centreX: w / 2 + (wanted.x - w / 2) * t, centreY: h / 2 + (wanted.y - h / 2) * t,
                                 width: cw, height: ch, angle: angle)
            return candidate.corners.allSatisfy { $0.x >= -1e-6 && $0.x <= w + 1e-6 && $0.y >= -1e-6 && $0.y <= h + 1e-6 }
        }
        if !inside(1) {
            var high = 1.0
            for _ in 0..<40 { let mid = (low + high) / 2; if inside(mid) { low = mid } else { high = mid } }
            t = low
        }
        return Crop(centreX: w / 2 + (wanted.x - w / 2) * t, centreY: h / 2 + (wanted.y - h / 2) * t,
                    width: cw, height: ch, angle: angle)
    }

    /// The cropped pixels, read with bilinear sampling. The output is the crop's size, rounded.
    public static func apply(_ rgba: [Float], width: Int, height: Int, frame: FrameV1) -> (rgba: [Float], width: Int, height: Int) {
        guard !frame.isWhole else { return (rgba, width, height) }
        let crop = crop(width: width, height: height, frame: frame)
        let ow = max(1, Int(crop.width.rounded())), oh = max(1, Int(crop.height.rounded()))
        let c = cos(crop.angle), s = sin(crop.angle)
        var output = [Float](repeating: 1, count: ow * oh * 4)
        for y in 0..<oh {
            for x in 0..<ow {
                let dx = (Double(x) + 0.5) / Double(ow) * crop.width - crop.width / 2
                let dy = (Double(y) + 0.5) / Double(oh) * crop.height - crop.height / 2
                let sx = crop.centreX + dx * c + dy * s - 0.5, sy = crop.centreY - dx * s + dy * c - 0.5
                let x0 = min(width - 1, max(0, Int(floor(sx)))), y0 = min(height - 1, max(0, Int(floor(sy))))
                let x1 = min(width - 1, x0 + 1), y1 = min(height - 1, y0 + 1)
                let tx = Float(min(1, max(0, sx - floor(sx)))), ty = Float(min(1, max(0, sy - floor(sy))))
                let o = 4 * (y * ow + x)
                for ch in 0..<4 {
                    let a = rgba[4 * (y0 * width + x0) + ch], b = rgba[4 * (y0 * width + x1) + ch]
                    let d = rgba[4 * (y1 * width + x0) + ch], e = rgba[4 * (y1 * width + x1) + ch]
                    output[o + ch] = (1 - ty) * ((1 - tx) * a + tx * b) + ty * ((1 - tx) * d + tx * e)
                }
            }
        }
        return (output, ow, oh)
    }

    /// A smaller copy whose longest edge (or width) is the size asked for, never larger than the photo. Each output pixel
    /// is the average of the pixels it covers; a light sharpening afterwards gives back the crispness a resize takes.
    public static func resize(_ rgba: [Float], width: Int, height: Int, to size: PhotoSize) -> (rgba: [Float], width: Int, height: Int) {
        guard let (ow, oh) = size.dimensions(width: width, height: height), ow < width || oh < height else {
            return (rgba, width, height)
        }
        let xScale = Double(width) / Double(ow), yScale = Double(height) / Double(oh)
        var output = [Float](repeating: 0, count: ow * oh * 4)
        for y in 0..<oh {
            let top = Double(y) * yScale, bottom = Double(y + 1) * yScale
            for x in 0..<ow {
                let left = Double(x) * xScale, right = Double(x + 1) * xScale
                var r = 0.0, g = 0.0, b = 0.0, a = 0.0, area = 0.0
                for sy in Int(top)..<min(height, Int(ceil(bottom))) {
                    let wy = min(bottom, Double(sy + 1)) - max(top, Double(sy))
                    for sx in Int(left)..<min(width, Int(ceil(right))) {
                        let weight = wy * (min(right, Double(sx + 1)) - max(left, Double(sx)))
                        let i = 4 * (sy * width + sx)
                        r += weight * Double(rgba[i]); g += weight * Double(rgba[i + 1])
                        b += weight * Double(rgba[i + 2]); a += weight * Double(rgba[i + 3])
                        area += weight
                    }
                }
                let o = 4 * (y * ow + x)
                output[o] = Float(r / area); output[o + 1] = Float(g / area)
                output[o + 2] = Float(b / area); output[o + 3] = Float(a / area)
            }
        }
        return (sharpen(output, width: ow, height: oh, amount: 0.35), ow, oh)
    }

    /// An unsharp mask of radius one pixel on the colour channels.
    static func sharpen(_ rgba: [Float], width: Int, height: Int, amount: Float) -> [Float] {
        guard width > 2, height > 2 else { return rgba }
        var output = rgba
        // A 3 × 3 binomial blur: 1 2 1 across, 1 2 1 down, over 16.
        for y in 0..<height {
            let up = max(0, y - 1), down = min(height - 1, y + 1)
            for x in 0..<width {
                let left = max(0, x - 1), right = min(width - 1, x + 1)
                let i = 4 * (y * width + x)
                for c in 0..<3 {
                    @inline(__always) func at(_ xx: Int, _ yy: Int) -> Float { rgba[4 * (yy * width + xx) + c] }
                    let blur = (4 * at(x, y) + 2 * (at(left, y) + at(right, y) + at(x, up) + at(x, down))
                                + at(left, up) + at(right, up) + at(left, down) + at(right, down)) / 16
                    output[i + c] = min(1, max(0, rgba[i + c] + amount * (rgba[i + c] - blur)))
                }
            }
        }
        return output
    }
}

/// Sizes for posting (N33). Each gives a long edge or a width; a photo is never made larger.
public enum PhotoSize: String, CaseIterable, Identifiable, Sendable {
    case full, web, instagram, youtube, uhd

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .full: "Full size"
        case .web: "Web, 2048 pixels on the long side"
        case .instagram: "Instagram, 1080 pixels wide"
        case .youtube: "YouTube thumbnail, 1280 pixels wide"
        case .uhd: "4K, 3840 pixels on the long side"
        }
    }

    /// The output size for a picture of this size, or nil to keep it.
    public func dimensions(width: Int, height: Int) -> (Int, Int)? {
        let w = Double(width), h = Double(height)
        let scale: Double
        switch self {
        case .full: return nil
        case .web: scale = 2048 / max(w, h)
        case .uhd: scale = 3840 / max(w, h)
        case .instagram: scale = 1080 / w
        case .youtube: scale = 1280 / w
        }
        guard scale < 1 else { return nil }
        return (max(1, Int((w * scale).rounded())), max(1, Int((h * scale).rounded())))
    }
}
