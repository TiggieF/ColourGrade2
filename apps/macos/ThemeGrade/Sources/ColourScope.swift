import SwiftUI

struct PreviewColour: Equatable, Sendable {
    let red: Int
    let green: Int
    let blue: Int

    init(_ red: Int, _ green: Int, _ blue: Int) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "#" { text.removeFirst() }
        guard text.count == 6, text.allSatisfy(\.isHexDigit), let value = Int(text, radix: 16) else { return nil }
        self.init(value >> 16, value >> 8 & 255, value & 255)
    }

    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    var colour: Color { Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }

    /// Compare the same area chosen by the creator, with no skin-tone template.
    /// Normalise brightness and avoid unstable ratios in dark samples.
    func hasLargeCastShift(from other: PreviewColour) -> Bool {
        let sum = Double(red + green + blue)
        let originalSum = Double(other.red + other.green + other.blue)
        guard min(sum, originalSum) >= 60 else { return false }
        return max(abs(Double(red) / sum - Double(other.red) / originalSum),
                   abs(Double(green) / sum - Double(other.green) / originalSum),
                   abs(Double(blue) / sum - Double(other.blue) / originalSum)) >= 0.06
    }

    func offset(from other: PreviewColour) -> String {
        String(format: "R%+d  G%+d  B%+d", red - other.red, green - other.green, blue - other.blue)
    }
}

/// Display-referred diagnostics only. Never used as inputs to a fit or as export evidence.
struct ColourScope: Sendable {
    let rgb: [[Int]]
    let bands: [PreviewColour?]
    let mean: PreviewColour
    let count: Int
    let statistics: PreviewStatistics

    func warnings(comparedWith target: ColourScope?) -> [String] {
        var issues = statistics.warnings
        if let target {
            let rg = mean.red - mean.green - (target.mean.red - target.mean.green)
            let bg = mean.blue - mean.green - (target.mean.blue - target.mean.green)
            if max(abs(rg), abs(bg)) >= 36 {
                issues.append("Possible colour cast. Check neutral areas against the reference.")
            }
            if target.count < 64 { issues.append("Few opaque reference pixels. Select a larger area.") }
        }
        return issues
    }

    private struct Accumulator {
        var r = 0, g = 0, b = 0, n = 0
        mutating func add(_ red: Int, _ green: Int, _ blue: Int) {
            r += red
            g += green
            b += blue
            n += 1
        }
        var mean: PreviewColour? {
            guard n > 0 else { return nil }
            return PreviewColour((r + n / 2) / n, (g + n / 2) / n, (b + n / 2) / n)
        }
    }

    static func read(_ image: CGImage, region: StillReferenceRectangle? = nil) -> Self? {
        let input: CGImage
        if let region {
            let unit = Double(StillReferenceRectangle.maximum)
            let bounds = CGRect(x: Double(region.minX) * Double(image.width) / unit,
                                y: Double(region.minY) * Double(image.height) / unit,
                                width: Double(region.maxX - region.minX) * Double(image.width) / unit,
                                height: Double(region.maxY - region.minY) * Double(image.height) / unit)
            guard region.isValid, let cropped = image.cropping(to: bounds.integral) else { return nil }
            input = cropped
        } else {
            input = image
        }
        let scale = min(1, 224 / Double(max(input.width, input.height)))
        let w = max(1, Int((Double(input.width) * scale).rounded()))
        let h = max(1, Int((Double(input.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                          CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(input, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var bins = Array(repeating: Array(repeating: 0, count: 128), count: 3)
        var tones = Array(repeating: Accumulator(), count: 6)
        var all = Accumulator()
        var statistics = PreviewStatistics()
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] == 255 {
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            bins[0][r / 2] += 1
            bins[1][g / 2] += 1
            bins[2][b / 2] += 1
            let luma = 213 * r + 715 * g + 72 * b
            let tone = luma * tones.count / 256_000
            statistics.add(r, g, b, luma: Double(luma) / 255_000)
            tones[tone].add(r, g, b)
            all.add(r, g, b)
        }
        guard let mean = all.mean else { return nil }
        return Self(rgb: bins, bands: tones.map(\.mean), mean: mean, count: all.n, statistics: statistics)
    }
}

private actor ScopeSampler {
    static let shared = ScopeSampler()

    func read(_ image: CGImage, _ region: StillReferenceRectangle?) -> ColourScope? {
        Task.isCancelled ? nil : ColourScope.read(image, region: region)
    }
}

private struct SampleKey: Equatable {
    let image: ObjectIdentifier
    let bounds: [Int]?
}

struct PreviewSample<Content: View>: View {
    let image: CGImage
    var region: StillReferenceRectangle?
    @ViewBuilder let content: (ColourScope?) -> Content
    @State private var value: ColourScope?
    @State private var sampled: SampleKey?

    var body: some View {
        let key = SampleKey(image: ObjectIdentifier(image), bounds: region?.boundsPPM)
        content(sampled == key ? value : nil)
            .task(id: key) {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                let next = await ScopeSampler.shared.read(image, region)
                guard !Task.isCancelled else { return }
                value = next
                sampled = key
            }
    }
}

struct ColourReadout: View {
    let value: PreviewColour
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(value.colour)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Desk.rule))
                .frame(width: 18, height: 16)
            Text(value.hex).font(Desk.mono).textSelection(.enabled)
        }.accessibilityElement(children: .combine)
    }
}

struct ScopeStrip: View {
    let image: CGImage
    let reference: CGImage?
    var label = "Result"
    var sourceRegion: StillReferenceRectangle?
    var referenceRegion: StillReferenceRectangle?
    /// Photos show the closeness score only after a match (N10).
    var showsScore = true
    @AppStorage(Preference.technical) private var technical = false
    @AppStorage(Preference.scopeKind) private var kind = ScopeKind.summary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Scope", selection: $kind) {
                ForEach(ScopeKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(maxWidth: 380)
            .help("Summary: histogram and colour bands. Waveform: brightness across the picture. Parade: red, green and blue apart. Vectorscope: hue and saturation.")
            if kind == .summary {
                summary.frame(height: 68)
            } else {
                ScopeGraph(image: image, kind: kind).frame(height: 180).frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 10)
        .background(Desk.base)
    }

    private var summary: some View {
        PreviewSample(image: image, region: sourceRegion) { sample in
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    DeskCaption(technical ? "sRGB · " + label : label)
                    histogram(sample)
                }.frame(maxWidth: 250)
                Divider()
                if let reference {
                    PreviewSample(image: reference, region: referenceRegion) { target in
                        palette(sample, target: target)
                    }
                } else {
                    palette(sample, target: nil)
                }
            }
        }
        .help("Approximate sampled preview. Swatches show six brightness bands from dark to light. A crop symbol marks a selected rectangle.")
    }

    private func palette(_ sample: ColourScope?, target: ColourScope?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ScopeDiagnostics(sample: sample, target: target, hasReference: reference != nil,
                             usesRegions: sourceRegion != nil || referenceRegion != nil, label: label, showsScore: showsScore)
            bands(label, sample, marked: sourceRegion != nil)
            if reference != nil { bands("Ref", target, marked: referenceRegion != nil) }
        }
    }

    private func bands(_ title: String, _ sample: ColourScope?, marked: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1).font(.caption).frame(width: 46, alignment: .leading)
            if marked { Image(systemName: "crop").font(.caption).accessibilityLabel("Selected region") }
            HStack(spacing: 2) {
                ForEach(0..<6) { i in
                    let tone = sample?.bands[i]
                    Rectangle().fill(tone?.colour ?? Desk.raised)
                        .overlay { if tone == nil { Text("·").foregroundStyle(Desk.muted) } }
                        .help(tone?.hex ?? "No opaque samples in this band")
                }
            }.clipShape(RoundedRectangle(cornerRadius: 4)).frame(height: 20)
            if technical {
                Text(sample?.mean.hex ?? "—").font(Desk.mono).frame(width: 60, alignment: .trailing).textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(marked ? "selection" : "image") mean sRGB \(sample?.mean.hex ?? "unavailable")")
    }

    private func histogram(_ sample: ColourScope?) -> some View {
        Canvas { context, size in
            for i in 1...3 {
                let x = CGFloat(i) * size.width / 4
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(Desk.rule))
            }
            guard let sample, let peak = sample.rgb.flatMap({ $0 }).max(), peak > 0 else { return }
            context.blendMode = .screen
            for (i, channel) in sample.rgb.enumerated() {
                var area = Path()
                area.move(to: CGPoint(x: 0, y: size.height))
                for (bin, count) in channel.enumerated() {
                    let y = size.height * (1 - sqrt(Double(count) / Double(peak)))
                    area.addLine(to: CGPoint(x: size.width * Double(bin) / Double(channel.count), y: y))
                    area.addLine(to: CGPoint(x: size.width * Double(bin + 1) / Double(channel.count), y: y))
                }
                area.addLine(to: CGPoint(x: size.width, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .color([Color.red, .green, .blue][i].opacity(0.86)))
            }
        }
        .background(Desk.canvas, in: RoundedRectangle(cornerRadius: 4))
        .accessibilityLabel("RGB histogram, square root scale, \(sample?.count ?? 0) opaque preview samples")
    }
}
