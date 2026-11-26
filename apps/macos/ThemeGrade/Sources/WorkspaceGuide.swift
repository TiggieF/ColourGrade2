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
                                 "Choose File → Open Sample to try a still, or import your own still or tagged SDR video. Select a clip in Projects. Save video adjustments with Save Scoped Grade.")
                    instructions("Review local masks",
                                 "Open Masks on a video clip. Review tracked samples before grading them. Assemble approved chunks when one local grade needs to span several chunks.")
                    instructions("Move a project",
                                 "Save a ThemeGrade bundle with linked originals for a smaller copy. Include Original Sources when the destination Mac needs its own copy.")
                    if let capabilities {
                        if capabilities.supportedExportPresets.isEmpty {
                            Text("No export presets passed this build’s local media checks.")
                        } else {
                            exportInstructions(capabilities)
                        }
                    } else {
                        Text("Export availability appears after the local media checks.")
                    }
                    if capabilities?.hostProfiles.isEmpty != false {
                        Text("Live editor compatibility is pending verification.")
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
