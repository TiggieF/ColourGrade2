import CoreGraphics
import SwiftUI

/// Waveform, RGB parade and vectorscope of the picture shown (N33). They read the displayed sRGB codes, with
/// Rec. 709 luma and chroma, so they show what the viewer and the export show. Display only: nothing is fitted to them.
struct ScopeReading: Sendable, Equatable {
    static let levels = 256
    static let columns = 256
    static let paradeColumns = 128
    /// Odd, so that no colour at all sits on the centre bin.
    static let vectorSize = 129

    /// Counts by column, then by level from black (0) to white (255).
    let waveform: [UInt32]
    /// Red, then green, then blue, each `paradeColumns` wide.
    let parade: [UInt32]
    /// Counts by Cb (left to right) and Cr (bottom to top), each from −0.5 to 0.5.
    let vector: [UInt32]
    let pixels: Int

    /// The vectorscope bin of a Cb or Cr value.
    static func vectorBin(_ value: Double) -> Int {
        min(vectorSize - 1, max(0, Int(((value + 0.5) * Double(vectorSize - 1)).rounded())))
    }

    static func measure(_ image: CGImage) -> ScopeReading? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? measure(rgba: bytes, width: width, height: height) : nil
    }

    static func measure(rgba: [UInt8], width: Int, height: Int) -> ScopeReading {
        var waveform = [UInt32](repeating: 0, count: columns * levels)
        var parade = [UInt32](repeating: 0, count: 3 * paradeColumns * levels)
        var vector = [UInt32](repeating: 0, count: vectorSize * vectorSize)
        let column = (0..<width).map { $0 * columns / width * levels }
        let paradeColumn = (0..<width).map { $0 * paradeColumns / width * levels }
        let channel = paradeColumns * levels
        // Luma and colour differences in 1/1024 of a code, from tables, so the loop only adds.
        let red = (0..<256).map { Int32(($0 * 2126 * 1024 + 5000) / 10000) }
        let green = (0..<256).map { Int32(($0 * 7152 * 1024 + 5000) / 10000) }
        let blue = (0..<256).map { Int32(($0 * 722 * 1024 + 5000) / 10000) }
        let scale = Double(vectorSize - 1) / 255 / 1024
        let cbScale = scale / 1.8556, crScale = scale / 1.5748
        let centre = Double(vectorSize - 1) / 2 + 0.5
        var counted = 0
        rgba.withUnsafeBufferPointer { pixels in
            waveform.withUnsafeMutableBufferPointer { wave in
                parade.withUnsafeMutableBufferPointer { rgb in
                    vector.withUnsafeMutableBufferPointer { vec in
                        for y in 0..<height {
                            let row = y * width * 4
                            for x in 0..<width {
                                let i = row + 4 * x
                                guard pixels[i + 3] != 0 else { continue }
                                let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                                let y1024 = red[r] + green[g] + blue[b]
                                let luma = Int((y1024 + 512) >> 10)
                                wave[column[x] + luma] += 1
                                let p = paradeColumn[x]
                                rgb[p + r] += 1
                                rgb[channel + p + g] += 1
                                rgb[2 * channel + p + b] += 1
                                let cb = min(vectorSize - 1, max(0, Int(Double(Int32(b << 10) - y1024) * cbScale + centre)))
                                let cr = min(vectorSize - 1, max(0, Int(Double(Int32(r << 10) - y1024) * crScale + centre)))
                                vec[cr * vectorSize + cb] += 1
                                counted += 1
                            }
                        }
                    }
                }
            }
        }
        return ScopeReading(waveform: waveform, parade: parade, vector: vector, pixels: counted)
    }
}

enum ScopeKind: String, CaseIterable, Identifiable {
    case summary = "Summary", waveform = "Waveform", parade = "Parade", vectorscope = "Vectorscope"
    var id: String { rawValue }
}

private actor ScopeMeter {
    static let shared = ScopeMeter()
    func read(_ image: CGImage) -> ScopeReading? { Task.isCancelled ? nil : ScopeReading.measure(image) }
}

/// One of the three scopes, drawn from a reading of the picture shown.
struct ScopeGraph: View {
    let image: CGImage
    let kind: ScopeKind
    @State private var reading: ScopeReading?
    @State private var read: ObjectIdentifier?

    var body: some View {
        let key = ObjectIdentifier(image)
        Group {
            if kind == .vectorscope {
                vectorscope(read == key ? reading : nil).aspectRatio(1, contentMode: .fit)
            } else {
                levels(read == key ? reading : nil)
            }
        }
        .task(id: key) {
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            let next = await ScopeMeter.shared.read(image)
            guard !Task.isCancelled else { return }
            reading = next
            read = key
        }
    }

    /// Waveform or parade: levels up the side, the picture's columns across.
    private func levels(_ reading: ScopeReading?) -> some View {
        Canvas { context, size in
            for step in 0...4 {
                let y = size.height * (1 - CGFloat(step) / 4)
                context.fill(Path(CGRect(x: 0, y: min(y, size.height - 1), width: size.width, height: 1)), with: .color(Desk.rule))
                context.draw(Text("\(step * 25)").font(.system(size: 9)).foregroundStyle(Desk.muted),
                             at: CGPoint(x: 10, y: max(7, min(size.height - 7, y - 6))))
            }
            guard let reading else { return }
            if kind == .parade {
                let third = size.width / 3
                for (index, tint) in [(0, (1.0, 0.25, 0.25)), (1, (0.3, 1.0, 0.3)), (2, (0.35, 0.5, 1.0))] {
                    let start = index * ScopeReading.paradeColumns * ScopeReading.levels
                    let counts = Array(reading.parade[start..<(start + ScopeReading.paradeColumns * ScopeReading.levels)])
                    if let picture = Self.picture(counts, columns: ScopeReading.paradeColumns, tint: tint) {
                        context.draw(Image(decorative: picture, scale: 1), in: CGRect(x: CGFloat(index) * third + 1, y: 0,
                                                                                       width: third - 2, height: size.height))
                    }
                }
            } else if let picture = Self.picture(reading.waveform, columns: ScopeReading.columns, tint: (0.55, 1.0, 0.6)) {
                context.draw(Image(decorative: picture, scale: 1), in: CGRect(origin: .zero, size: size))
            }
        }
        .background(Color.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 4))
        .accessibilityElement()
        .accessibilityLabel(kind == .parade ? "RGB parade" : "Waveform")
        .accessibilityValue(reading.map { "\($0.pixels) pixels, levels from 0 to 100 percent" } ?? "Measuring")
    }

    private func vectorscope(_ reading: ScopeReading?) -> some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let frame = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            /// Where a chroma pair lands: Cb to the right, Cr up.
            func point(_ cb: Double, _ cr: Double) -> CGPoint {
                CGPoint(x: centre.x + CGFloat(cb) * side, y: centre.y - CGFloat(cr) * side)
            }
            context.stroke(Path(ellipseIn: frame.insetBy(dx: 1, dy: 1)), with: .color(Desk.rule))
            context.stroke(Path { $0.move(to: CGPoint(x: frame.minX, y: centre.y)); $0.addLine(to: CGPoint(x: frame.maxX, y: centre.y))
                $0.move(to: CGPoint(x: centre.x, y: frame.minY)); $0.addLine(to: CGPoint(x: centre.x, y: frame.maxY)) },
                           with: .color(Desk.rule.opacity(0.6)))
            if let reading, let picture = Self.picture(reading.vector, columns: ScopeReading.vectorSize,
                                                       rows: ScopeReading.vectorSize, tint: (0.85, 0.95, 0.85), byColumn: false) {
                context.draw(Image(decorative: picture, scale: 1), in: frame)
            }
            // Targets for 75% colour bars.
            for (name, rgb) in ScopeTargets.bars {
                let (cb, cr) = ScopeTargets.chroma(rgb)
                let at = point(cb, cr)
                context.stroke(Path(CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10)), with: .color(Desk.muted))
                context.draw(Text(name).font(.system(size: 9)).foregroundStyle(Desk.muted),
                             at: CGPoint(x: at.x + (cb >= 0 ? 12 : -12), y: at.y - 9))
            }
            // Skin tones fall near this line, but real skin covers a curved range around it: a rough guide only.
            let angle = ScopeTargets.skinAngle * .pi / 180
            let end = point(0.5 * cos(angle), 0.5 * sin(angle))
            context.stroke(Path { $0.move(to: centre); $0.addLine(to: end) },
                           with: .color(Color.orange.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            context.draw(Text("Skin, rough guide").font(.system(size: 9)).foregroundStyle(Color.orange.opacity(0.85)),
                         at: CGPoint(x: (centre.x + end.x) / 2 - 28, y: (centre.y + end.y) / 2 - 8))
        }
        .background(Color.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 4))
        .accessibilityElement()
        .accessibilityLabel("Vectorscope")
        .accessibilityValue(reading.map { "\($0.pixels) pixels. Distance from the centre is saturation; the angle is hue" } ?? "Measuring")
    }

    /// A small picture of the counts, brighter where more pixels fall, on a log scale so faint traces still show.
    static func picture(_ counts: [UInt32], columns: Int, rows: Int = ScopeReading.levels,
                        tint: (Double, Double, Double), byColumn: Bool = true) -> CGImage? {
        guard let peak = counts.max(), peak > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let scale = 1 / log(1 + Double(peak))
        var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
        for column in 0..<columns {
            for row in 0..<rows {
                let count = byColumn ? counts[column * rows + row] : counts[row * columns + column]
                guard count > 0 else { continue }
                let value = min(1, 0.25 + 0.75 * log(1 + Double(count)) * scale)
                let i = ((rows - 1 - row) * columns + column) * 4
                bytes[i] = UInt8(255 * value * tint.0)
                bytes[i + 1] = UInt8(255 * value * tint.1)
                bytes[i + 2] = UInt8(255 * value * tint.2)
                bytes[i + 3] = UInt8(255 * value)
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

enum ScopeTargets {
    /// 75% colour bars in sRGB codes from 0 to 1.
    static let bars: [(String, (Double, Double, Double))] = [
        ("Yl", (0.75, 0.75, 0)), ("Cy", (0, 0.75, 0.75)), ("G", (0, 0.75, 0)),
        ("Mg", (0.75, 0, 0.75)), ("R", (0.75, 0, 0)), ("B", (0, 0, 0.75))
    ]
    /// The usual skin-tone line, 123° anticlockwise from the Cb axis.
    static let skinAngle = 123.0

    static func luma(_ rgb: (Double, Double, Double)) -> Double { 0.2126 * rgb.0 + 0.7152 * rgb.1 + 0.0722 * rgb.2 }

    static func chroma(_ rgb: (Double, Double, Double)) -> (Double, Double) {
        let y = luma(rgb)
        return ((rgb.2 - y) / 1.8556, (rgb.0 - y) / 1.5748)
    }
}
