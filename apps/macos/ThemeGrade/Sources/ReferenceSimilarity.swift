import SwiftUI

/// Opaque, display-referred preview samples only. Changes in scene content or
/// crops can affect these statistics even with the same underlying grade.
struct PreviewStatistics: Sendable {
    private var count = 0
    private var luma = 0.0, squaredLuma = 0.0, saturationSum = 0.0
    private var shadows = 0, highlights = 0, channelPeaks = 0
    private var redGreen = Array(repeating: 0, count: 64)
    private var blueGreen = Array(repeating: 0, count: 64)

    mutating func add(_ r: Int, _ g: Int, _ b: Int, luma y: Double) {
        count += 1
        luma += y
        squaredLuma += y * y
        let high = max(r, g, b), low = min(r, g, b)
        // Avoid treating tiny near-black channel noise as fully saturated.
        saturationSum += Double(high - low) / Double(max(high, 16))
        redGreen[(r - g + 256) / 8] += 1
        blueGreen[(b - g + 256) / 8] += 1
        if high <= 3 { shadows += 1 }
        if low >= 252 { highlights += 1 }
        else if high >= 254 { channelPeaks += 1 }
    }

    private var total: Double { Double(max(count, 1)) }
    private var brightness: Double { luma / total }
    private var contrast: Double { sqrt(max(0, squaredLuma / total - brightness * brightness)) }
    private var saturation: Double { saturationSum / total }

    func similarity(to target: Self) -> ReferenceSimilarity {
        // Compare the two chroma distributions independently of brightness.
        // Cumulative differences retain hue shifts that cancel in a global mean.
        func distance(_ a: [Int], _ b: [Int]) -> Double {
            var difference = 0.0, sum = 0.0
            for index in a.indices {
                difference += Double(a[index]) / total - Double(b[index]) / target.total
                sum += abs(difference)
            }
            return sum * 8 / 255
        }
        let colour = (distance(redGreen, target.redGreen) + distance(blueGreen, target.blueGreen)) / 2
        return ReferenceSimilarity(colour: min(1, colour),
                                   brightness: abs(brightness - target.brightness),
                                   contrast: min(1, 2 * abs(contrast - target.contrast)),
                                   saturation: abs(saturation - target.saturation))
    }

    var warnings: [String] {
        var issues: [String] = []
        if count < 64 { issues.append("Very few opaque samples. Try a larger area.") }
        func check(_ samples: Int, threshold: Double, label: String) {
            let fraction = Double(samples) / total
            if fraction >= threshold {
                issues.append("\(fraction.formatted(.percent.precision(.fractionLength(0)))) \(label)")
            }
        }
        check(shadows, threshold: 0.02, label: "near black. Check shadow detail.")
        check(highlights, threshold: 0.02, label: "near white. Check highlight detail.")
        check(channelPeaks, threshold: 0.05, label: "near a channel limit. Check saturated areas.")
        if contrast < 0.03 { issues.append("Very little tonal variation. Check the range of tones.") }
        if saturation > 0.75 { issues.append("High average saturation. Check skin and brand colours.") }
        return issues
    }
}

struct ReferenceSimilarity: Equatable, Sendable {
    let colour: Double
    let brightness: Double
    let contrast: Double
    let saturation: Double

    /// Each component is a normalised distance. A large mismatch in one
    /// dimension should remain visible even when three dimensions are close.
    var score: Int {
        let squared = [colour, brightness, contrast, saturation].reduce(0.0) { $0 + $1 * $1 }
        return Self.points(sqrt(squared / 4))
    }

    static func points(_ distance: Double) -> Int {
        Int(((1 - min(1, max(0, distance))) * 100).rounded())
    }
}

struct ScopeDiagnostics: View {
    let sample: ColourScope?
    let target: ColourScope?
    let hasReference: Bool
    let usesRegions: Bool
    let label: String
    /// The closeness score only means something once a match exists (N10).
    var showsScore = true
    @State private var showsDetails = false

    var body: some View {
        let similarity = showsScore ? target.flatMap { ref in sample?.statistics.similarity(to: ref.statistics) } : nil
        let warnings = sample?.warnings(comparedWith: target) ?? []
        Button { showsDetails.toggle() } label: {
            HStack(spacing: 5) {
                if !warnings.isEmpty {
                    Text(warnings.count == 1 ? "1 note" : "\(warnings.count) notes")
                        .accessibilityLabel("\(warnings.count) preview notes")
                }
                if let similarity {
                    if !warnings.isEmpty { Text("·").accessibilityHidden(true) }
                    Text("Close to reference: \(similarity.score)/100").monospacedDigit()
                } else if showsScore && hasReference {
                    if !warnings.isEmpty { Text("·").accessibilityHidden(true) }
                    Text("Close to reference: —")
                } else if warnings.isEmpty {
                    Text("Details")
                }
                Image(systemName: "info.circle")
            }.font(.caption.weight(.medium)).foregroundStyle(Desk.muted)
        }.buttonStyle(.plain)
            .help(warnings.first.map { "Worth checking: \($0)" }
                  ?? (showsScore ? "How close the result is to the reference, and anything worth checking"
                                 : "The closeness score appears after you match. Click for details."))
            .popover(isPresented: $showsDetails) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(label) · \(usesRegions ? "Selected areas" : "Full frame")").font(.headline)
                    if let similarity {
                        row("Colour", similarity.colour)
                        row("Brightness", similarity.brightness)
                        row("Contrast", similarity.contrast)
                        row("Saturation", similarity.saturation)
                        Text("The score combines differences in colour distributions, average brightness, tonal spread and average saturation. Higher means closer. Scene content and framing can change the score.")
                            .font(.caption)
                        Divider()
                    } else if hasReference && showsScore {
                        Text("Both samples need opaque pixels to compare.")
                    } else if hasReference {
                        Text("Match to the reference to see how close the result is.")
                    }
                    if warnings.isEmpty {
                        Text(sample == nil ? "No opaque sample available." : "No preview checks flagged.")
                    }
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning, systemImage: "info.circle")
                    }
                    Text("Approximate sRGB preview. Check the image for clipping and inspect skin, logos and protected areas separately. A high score cannot verify those details or a whole video.")
                        .font(.caption).foregroundStyle(Desk.muted)
                }.frame(width: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding()
            }
    }

    private func row(_ title: String, _ distance: Double) -> some View {
        HStack {
            Text(title).frame(width: 84, alignment: .leading)
            ProgressView(value: max(0, 1 - distance)).tint(Desk.accent)
            Text("\(ReferenceSimilarity.points(distance))/100").monospacedDigit().frame(width: 60, alignment: .trailing)
        }.accessibilityElement(children: .combine)
    }
}
