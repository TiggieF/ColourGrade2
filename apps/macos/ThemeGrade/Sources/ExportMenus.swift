import SwiftUI
import ThemeGradeMedia

extension Studio {
    /// Export uses the saved grade, so previews, drafts and busy states block it.
    var canExportStill: Bool {
        recipe != nil && photo != nil && nativeExport == nil && !isBusy && !bypass
            && activeCandidate == nil && draft == nil && pendingStillRegionFit == nil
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
        Divider()
        Button("Look as 3D LUT (.cube)…") { studio.exportLUT() }
            .disabled(!supports("lut_cube_global") || studio.recipe?.hasSpatialEdits == true)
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
        if video.studio.finalCutTimeline != nil {
            Divider()
            Button("Return Graded Timeline to Final Cut…") { video.exportFinalCutTimeline() }
                .disabled(video.projectHasDraft)
        }
    }

    private func supports(_ preset: String) -> Bool { capabilities?.supports(preset: preset) == true }
}
