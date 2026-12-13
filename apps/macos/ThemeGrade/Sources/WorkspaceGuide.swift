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
                    instructions("Choose a look",
                                 "In Match, choose a photo or a video frame. Choose Full look, Colour or Tone, then refine the individual controls. Use Pair to compare the result with the reference. Use Split to compare the original with the result.")
                    instructions("Calibrate a photo or paused frame",
                                 "Choose Match → Calibrate Look. Check the proposed full look beside the active reference. For a different scene, try Tonal palette. Add up to four colour guides by sampling the LUT input and the target. Pin a region if the same shade needs two treatments.")
                    instructions("Match texture",
                                 "Local contrast starts off. Match uses detail from aligned areas. Manual adjusts shadows, midtones and highlights separately. A spatial adjustment requires a rendered photo or movie. Choose Remove local contrast before exporting a .cube.")
                    instructions("Check a changing shot",
                                 "Choose Calibrate Across Frames or select an approved track and calibrate on that subject. Check two to five frames from a single shot. For white balance, use a neutral surface. The look covers the whole clip and the lighting adjustment runs from the first to the last selected frame.")
                    instructions("Compare references",
                                 "Save up to three photos or frames and choose one to drive the match. Try Subtle, Balanced or Strong. The four similarity readings compare sampled previews. Check faces, shadows and logos yourself before applying.")
                    instructions("Keep a look as the light changes",
                                 "Save the match. In Match → Adaptive lighting, choose a frame with the lighting you want to keep. Mark a stable patch or measure an approved track. Choose Correct subject separately to adjust it before the look. For Also adapt background, mark a separate patch the subject never crosses. Review skipped frames and intentional light changes before applying.")
                    instructions("Check the saved video grade",
                                 "Pause with a reference open and choose Match → Check colour drift. Pick a reference, paused frame or stable patch and choose Check every frame. Inspect flagged frames. Unverified means there was too little reliable evidence to judge.")
                    instructions("Develop camera media",
                                 "Open Import → Develop Camera Media for either input. For Log, confirm curve, gamut, range and the matching technical cube. Try Highlight roll-off or Shadow lift before grading. Clipped detail cannot be restored. Choose Match → Inspect Match Inputs to check both SDR files, development settings and the selected frame.")
                    instructions("Read colours",
                                 "Toggle the chart in the viewer toolbar. The histogram shows the result. Swatches span six brightness ranges. Hex values average opaque sRGB preview samples. On photos, mark corresponding regions to compare their means. These values can change with preview resolution.")
                    instructions("Protect saved colours",
                                 "Before matching, open Protect. On a still, mark skin, a brand colour or another area. A box freezes every colour inside it. A target hex value only checks the current sample. Apply a grade before approving or remembering it.")
                    instructions("Review local masks",
                                 "Pause video and open Protect. Choose Find faces and people or draw a mask. Check the edges, save, approve and choose Track Frames. Review the track before grading. Pin only areas you want to keep unchanged. Assemble approved chunks when one local grade needs to span several chunks.")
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
                Text("Use tagged PNG or single-image TIFF (uncompressed or LZW). For an untagged RGB JPEG, explicitly declare sRGB. Supported Display P3 and iPhone HEIC photos are converted to SDR sRGB on import.")
                    .font(.caption)
                row("Video import · SDR Rec.709", value: supported(videos, by: manifest))
                Text("Use progressive MOV or MP4 with mono or stereo AAC or PCM at 44.1 or 48 kHz. HDR video import is unavailable.")
                    .font(.caption)
                row("Camera development", value: "Experimental · SDR output")
                Text("Try an explicitly identified Log file with a technical cube, a compatible mosaiced DNG or a silent, numbered CinemaDNG sequence at fixed frame rate. Camera colour accuracy needs independent checks.")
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
