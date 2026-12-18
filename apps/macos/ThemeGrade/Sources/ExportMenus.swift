import SwiftUI
import ThemeGradeMedia

extension Studio {
    /// Export uses the saved grade, so previews, drafts and busy states block it.
    var canExportStill: Bool {
        recipe != nil && preview != nil && nativeExport == nil && !isBusy && !bypass
            && !isPreviewing && draft == nil && pendingStillRegionFit == nil
    }
}

/// The same export choices for the toolbar, the step bar and the File menu.
struct StillExportItems: View {
    let studio: Studio
    let capabilities: CapabilityManifest?

    var body: some View {
        Button("PNG, 16-bit…") { studio.exportStill(.png) }
            .disabled(!supports(StillExportPreset.png.rawValue))
        Button("JPEG…") { studio.exportStill(.jpeg) }
            .disabled(!supports(StillExportPreset.jpeg.rawValue))
        Menu("JPEG with Background") {
            Button("On Black…") { studio.exportStill(.jpeg, background: [0, 0, 0]) }
            Button("On White…") { studio.exportStill(.jpeg, background: [1, 1, 1]) }
        }.disabled(!supports(StillExportPreset.jpeg.rawValue))
        Button("Before and After Card…") { studio.exportBeforeAfter() }
            .help("One picture to share: the original and the graded photo side by side, with its name")
        Divider()
        Button("Colours as a LUT (.cube)…") { studio.exportLUT() }
            .disabled(!supports("lut_cube_global"))
    }

    private func supports(_ preset: String) -> Bool { capabilities?.supports(preset: preset) == true }
}

struct VideoExportItems: View {
    let video: VideoStudio
    let capabilities: CapabilityManifest?

    var body: some View {
        Button("ProRes 422 HQ Master…") { video.exportVideo(.masterProRes422HQ) }
            .disabled(!supports(VideoEncodePreset.masterProRes422HQ.rawValue))
        Button("H.264 Review Copy…") { video.exportVideo(.reviewH264) }
            .disabled(!supports(VideoEncodePreset.reviewH264.rawValue))
        Button("HEVC Copy, Smaller…") { video.exportVideo(.reviewHEVC) }
            .disabled(!supports(VideoEncodePreset.reviewHEVC.rawValue))
            .help("10-bit HEVC (MP4): smaller than H.264 for the same picture. Plays on recent Macs, iPhones and most sites.")
        Divider()
        Button("Colours as a LUT (.cube)…") { video.exportLUT() }
            .disabled(!supports("lut_cube_global"))
        if video.studio.finalCutTimeline != nil {
            Button("Return Graded Timeline to Final Cut…") { video.exportFinalCutTimeline() }
                .disabled(video.projectHasDraft)
        }
    }

    private func supports(_ preset: String) -> Bool { capabilities?.supports(preset: preset) == true }
}
