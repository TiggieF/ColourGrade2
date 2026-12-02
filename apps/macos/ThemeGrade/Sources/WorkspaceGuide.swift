import SwiftUI
import ThemeGradeMedia

struct WorkspaceGuide: View {
    @Binding var isExpanded: Bool
    let capabilities: CapabilityManifest?

    var body: some View {
        Section {
            DisclosureGroup("ThemeGrade Guide", isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    instructions("Start grading",
                                 "Choose File → Open Sample to try a still. See Media Capabilities for the SDR formats this Mac checked. Select a clip in Projects. Save video adjustments with Save Scoped Grade.")
                    instructions("Review local masks",
                                 "Open Masks on a video clip. Review tracked samples before grading them. Assemble approved chunks when one local grade needs to span several chunks.")
                    instructions("Move a project",
                                 "Save a ThemeGrade bundle with linked originals for a smaller copy. Include Original Sources when the destination Mac needs its own copy.")
                    if let capabilities {
                        if !capabilities.supportedExportPresets.contains(where: { capabilities.supports(preset: $0) }) {
                            Text("No export presets passed this build’s local media checks.")
                        } else {
                            exportInstructions(capabilities)
                        }
                    } else {
                        Text("Export availability appears after the local media checks.")
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private func exportInstructions(_ manifest: CapabilityManifest) -> some View {
        if manifest.supports(preset: VideoEncodePreset.masterProRes422HQ.rawValue) {
            instructions("ProRes 422 HQ Master",
                         "Use for full-resolution, tagged Rec.709 SDR video. Save the scoped grade and choose the source range before exporting.")
        }
        if manifest.supports(preset: VideoEncodePreset.reviewH264.rawValue) {
            instructions("H.264 Review Copy",
                         "Use for a smaller Rec.709 SDR review file. The selected review timing and audio settings apply.")
        }
        if manifest.supports(preset: StillExportPreset.png.rawValue) {
            instructions("16-bit sRGB PNG", "Use when you need a lossless still with transparency.")
        }
        if manifest.supports(preset: StillExportPreset.jpeg.rawValue) {
            instructions("sRGB JPEG", "Use for a compact still. Choose a background if the still has transparency.")
        }
        if manifest.supports(preset: "lut_cube_global") {
            instructions("3D LUT and Manifest",
                         "Use for a static global still grade. For a grade with local masks, an appearance lock or time-varying settings, export rendered media.")
        }
    }

    private func instructions(_ heading: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(heading).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(description).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct WorkspaceMediaCapabilities: View {
    let manifest: CapabilityManifest?
    let status: String

    private let stills = [
        (codec: "png8", title: "PNG (8-bit)"), (codec: "png16", title: "PNG (16-bit)"),
        (codec: "jpeg", title: "RGB JPEG"), (codec: "tiff", title: "RGB TIFF")
    ]
    private let videos = [
        (codec: "h264", title: "H.264"), (codec: "prores422", title: "ProRes 422"),
        (codec: "prores422hq", title: "ProRes 422 HQ"), (codec: "hevc", title: "HEVC Main / Main10")
    ]

    var body: some View {
        Section("Media Capabilities") {
            Text(status).font(.caption)
            if let manifest {
                row("Still import · SDR sRGB", value: supported(stills, by: manifest))
                Text("Use tagged PNG or single-image TIFF (uncompressed or LZW). For an untagged RGB JPEG, explicitly declare sRGB.")
                    .font(.caption)
                row("Video import · SDR Rec.709", value: supported(videos, by: manifest))
                Text("Use progressive MOV or MP4. Log and HDR are unavailable. Supported audio is mono or stereo AAC or PCM at 44.1 or 48 kHz.")
                    .font(.caption)
                let unavailable = (stills + videos).filter { !manifest.supports(codec: $0.codec) }.map(\.title)
                if !unavailable.isEmpty {
                    row("Unavailable formats", value: unavailable.joined(separator: ", "))
                }
                if let pixels = manifest.resourceLimits["maximumStillPixels"],
                   let edge = manifest.resourceLimits["maximumStillEdge"] {
                    row("Still limits", value: "\(pixels.formatted()) pixels and \(edge.formatted()) per edge")
                }
                if let wide = manifest.resourceLimits["maximumVideoLongEdge"],
                   let narrow = manifest.resourceLimits["maximumVideoShortEdge"],
                   let rate = manifest.resourceLimits["maximumVideoFPS"],
                   let seconds = manifest.resourceLimits["maximumVideoSeconds"] {
                    let duration = Duration.seconds(seconds).formatted(.units(allowed: [.minutes]))
                    row("Video limits", value: "\(wide) × \(narrow), landscape or portrait, \(rate) fps, \(duration)")
                }
                row("Export presets", value: exportPresets(manifest))
            }
            row("Final Cut Pro", value: "Live compatibility unverified")
            row("DaVinci Resolve", value: "Live compatibility unverified")
            row("Live cloud model", value: "Off by default. Setup and a separate model check are required.")
        }
    }

    private func row(_ title: String, value: String) -> some View {
        LabeledContent(title, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(value)
    }

    private func supported(_ formats: [(codec: String, title: String)], by manifest: CapabilityManifest) -> String {
        let available = formats.filter { manifest.supports(codec: $0.codec) }.map(\.title)
        return available.isEmpty ? "Unavailable" : available.joined(separator: ", ")
    }

    private func exportPresets(_ manifest: CapabilityManifest) -> String {
        let titles: [(id: String, title: String)] = [
            (StillExportPreset.png.rawValue, "16-bit sRGB PNG"), (StillExportPreset.jpeg.rawValue, "sRGB JPEG"),
            (VideoEncodePreset.masterProRes422HQ.rawValue, "ProRes 422 HQ Master"),
            (VideoEncodePreset.reviewH264.rawValue, "H.264 Review Copy"), ("lut_cube_global", "3D LUT and Manifest")
        ]
        let available = titles.filter { manifest.supports(preset: $0.id) }.map(\.title)
        return available.isEmpty ? "Unavailable" : available.joined(separator: ", ")
    }
}
