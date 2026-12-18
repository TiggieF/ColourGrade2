import CoreGraphics
import Foundation
import simd
import ThemeGradeContracts

/// Shrinks a picture by averaging whole pixels in linear light, each weighted by how much of it a new pixel covers.
struct AreaResize {
    typealias Pixel = SIMD4<Double>

    let width: Int, height: Int, outWidth: Int, outHeight: Int
    private let columns: [Span]

    /// The old pixels under one new pixel along one side, and how much of the first and last it covers.
    private struct Span {
        let first: Int, last: Int, head: Double, tail: Double

        init(_ index: Int, step: Double, count: Int) {
            let start = Double(index) * step, end = Double(index + 1) * step
            first = Int(start)
            last = min(count, Int(ceil(end))) - 1
            head = min(end, Double(first + 1)) - start
            tail = last == first ? head : min(end, Double(last + 1)) - Double(last)
        }

        func weight(_ i: Int) -> Double { i == first ? head : i == last ? tail : 1 }
    }

    init(width: Int, height: Int, outWidth: Int, outHeight: Int) {
        (self.width, self.height, self.outWidth, self.outHeight) = (width, height, outWidth, outHeight)
        let step = Double(width) / Double(outWidth)
        columns = (0..<outWidth).map { Span($0, step: step, count: width) }
    }

    /// `row` fills one old row with linear colour times its alpha. The result is encoded and not multiplied by alpha.
    func run(encode: @escaping @Sendable (Double) -> Double,
             row: @escaping @Sendable (_ y: Int, _ into: UnsafeMutablePointer<Pixel>) -> Void) -> [Float] {
        let step = Double(height) / Double(outHeight), share = 1 / (step * Double(width) / Double(outWidth))
        let bands = min(outHeight, ProcessInfo.processInfo.activeProcessorCount * 2)
        let (width, height, outWidth, outHeight, columns) = (width, height, outWidth, outHeight, columns)
        return [Float](unsafeUninitializedCapacity: outWidth * outHeight * 4) { output, count in
            nonisolated(unsafe) let out = output.baseAddress!
            DispatchQueue.concurrentPerform(iterations: bands) { band in
                let line = UnsafeMutablePointer<Pixel>.allocate(capacity: width)
                let shrunk = UnsafeMutablePointer<Pixel>.allocate(capacity: outWidth)
                let sum = UnsafeMutablePointer<Pixel>.allocate(capacity: outWidth)
                defer { line.deallocate(); shrunk.deallocate(); sum.deallocate() }
                var held = -1
                for y in (band * outHeight / bands)..<((band + 1) * outHeight / bands) {
                    let rows = Span(y, step: step, count: height)
                    sum.initialize(repeating: .zero, count: outWidth)
                    for sy in rows.first...rows.last {
                        if sy != held {
                            row(sy, line)
                            columns.withUnsafeBufferPointer { columns in
                                for x in 0..<outWidth {
                                    let span = columns[x]
                                    var total = line[span.first] * span.head
                                    if span.last > span.first {
                                        for sx in (span.first + 1)..<span.last { total += line[sx] }
                                        total += line[span.last] * span.tail
                                    }
                                    shrunk[x] = total
                                }
                            }
                            held = sy
                        }
                        let weight = rows.weight(sy)
                        for x in 0..<outWidth { sum[x] += shrunk[x] * weight }
                    }
                    for x in 0..<outWidth {
                        let to = out + (y * outWidth + x) * 4, alpha = sum[x].w
                        to[3] = Float(alpha * share)
                        for c in 0..<3 { to[c] = alpha > 1e-8 ? Float(encode(sum[x][c] / alpha)) : 0 }
                    }
                }
            }
            count = outWidth * outHeight * 4
        }
    }
}

extension StillMedia {
    /// A photo at screen size, straight from the file: the same colours as opening it whole and shrinking it, without
    /// ever holding every pixel as full-precision numbers.
    /// `reduced` lets a large JPEG decode at a fraction of its size first, for small tiles. The picture then differs
    /// slightly from the exact one, well under what the eye sees at that size (N24).
    public static func openPreview(_ bytes: Data, declareSRGB: Bool = false, maxEdge: Int = 1280, reduced: Bool = false) throws -> StillImage {
        try readPreview(bytes, declareSRGB: declareSRGB, maxEdge: maxEdge, reduced: reduced).preview
    }

    /// The same, with the size of the whole photo the right way up.
    public static func readPreview(_ bytes: Data, declareSRGB: Bool = false, maxEdge: Int = 1280,
                                   checkingCodec: ((String) throws -> Void)? = nil, reduced: Bool = false) throws
        -> (preview: StillImage, width: Int, height: Int) {
        let found = try checked(bytes, declareSRGB: declareSRGB, checkingCodec: checkingCodec, reducedFor: reduced ? maxEdge : nil)
        let width = found.image.width, height = found.image.height, turned = found.orientation >= 5
        let size = turned ? (found.height, found.width) : (found.width, found.height)
        guard [.none, .noneSkipLast, .noneSkipFirst].contains(found.image.alphaInfo) else {
            return (try open(bytes, declareSRGB: declareSRGB).preview(maxEdge: maxEdge), size.0, size.1)
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw StillMediaError.decodeFailed }
        // 16-bit whole numbers hold every 8- and 16-bit file exactly.
        let flags = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8,
                                      space: space, bitmapInfo: flags) else { throw StillMediaError.decodeFailed }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(found.image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { throw StillMediaError.decodeFailed }
        try Task.checkCancellation()
        nonisolated(unsafe) let pixels = data.bindMemory(to: UInt16.self, capacity: width * height * 4)
        let small = shrink(pixels, width: width, height: height, maxEdge: maxEdge)
        withExtendedLifetime(context) {}
        let preview = StillImage(
            width: turned ? small.height : small.width, height: turned ? small.width : small.height, orientation: found.orientation,
            sourceDigest: ContentDigest.sha256(bytes), profileWasDeclared: !found.isTagged,
            rgba: orient(small.rgba, width: small.width, height: small.height, orientation: found.orientation)
        )
        return (preview, size.0, size.1)
    }

    /// Opaque 16-bit pixels at screen size, or as they are when they already fit.
    static func shrink(_ pixels: UnsafePointer<UInt16>, width: Int, height: Int, maxEdge: Int,
                       levels: PixelLevels = .read) -> (rgba: [Float], width: Int, height: Int) {
        nonisolated(unsafe) let pixels = pixels
        let scale = min(1, Double(maxEdge) / Double(max(width, height)))
        let outWidth = max(1, Int((Double(width) * scale).rounded())), outHeight = max(1, Int((Double(height) * scale).rounded()))
        if scale == 1 {
            let values = levels.values
            return ((0..<(width * height * 4)).map { (i: Int) -> Float in i % 4 == 3 ? 1 : values[Int(pixels[i])] }, width, height)
        }
        let small = levels.light.withUnsafeBufferPointer { steps -> [Float] in
            nonisolated(unsafe) let steps = steps.baseAddress!
            return AreaResize(width: width, height: height, outWidth: outWidth, outHeight: outHeight).run(encode: sRGB) { y, line in
                let from = pixels + y * width * 4
                for x in 0..<width {
                    let red = steps[Int(from[4 * x])], green = steps[Int(from[4 * x + 1])], blue = steps[Int(from[4 * x + 2])]
                    line[x] = AreaResize.Pixel(red, green, blue, 1)
                }
            }
        }
        return (small, outWidth, outHeight)
    }

}

/// The decimal number macOS gives each 16-bit step, and its linear light.
struct PixelLevels: Sendable {
    let values: [Float]
    let light: [Double]

    private init(_ values: [Float]) {
        self.values = values
        light = values.map { StillMedia.linear(Double($0)) }
    }

    /// For a file that is read as it is.
    static let read = PixelLevels((0...65535).map { Float($0) / 65535 })

    /// For a converted photo. A PNG with an alpha channel comes back with slightly different rounding, and that is how
    /// converted photos have always been read. Asking macOS keeps every export of them the same to the last bit.
    static let converted: PixelLevels = {
        let steps = (0..<65536).flatMap { code -> [Float] in
            let value = Float(code) / 65535
            return [value, value, value, 1]
        }
        guard let file = try? StillMedia.encode(steps, width: 256, height: 256, preset: .png), let image = try? StillMedia.open(file) else { return read }
        return PixelLevels((0..<65536).map { image.rgba[$0 * 4] })
    }()
}
