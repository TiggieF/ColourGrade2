import AppKit
import Foundation
import ThemeGradeContracts
import ThemeGradeFCPXML
import ThemeGradePersistence
import UniformTypeIdentifiers

extension VideoStudio {
    func exportFinalCutTimeline() {
        guard let project = studio.project, studio.finalCutTimeline != nil, operation == nil, !projectHasDraft,
              let state = studio.coordinator, let renderer = studio.renderer else { return }
        do {
            let dtd = try FCPWorkspace.reviewedDTD()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "fcpxmld", conformingTo: .package) ?? .package]
            panel.nameFieldStringValue = project.name.replacingOccurrences(of: "/", with: "-") + " — ThemeGrade.fcpxmld"
            panel.message = "Return the saved grades as one duplicate timeline with ProRes clips and the source audio."
            let handles = NSButton(checkboxWithTitle: "Include up to one second of source handles", target: nil, action: nil)
            handles.state = .on
            handles.sizeToFit()
            panel.accessoryView = handles
            panel.chooseWorkspaceURL { [weak self] target in
                guard let self, self.studio.project?.id == project.id, self.operation == nil, !self.projectHasDraft else { return }
                let includeHandles = handles.state == .on
                self.stop()
                self.issue = nil
                self.launchOperation(status: "Rechecking the saved Final Cut timeline…") { video, generation in
                    let bundle = video.studio.finalCutAudioBundles[project.id]
                    var accesses = Set<URL>()
                    func authorize(_ url: URL) {
                        if !accesses.contains(url), url.startAccessingSecurityScopedResource() { accesses.insert(url) }
                    }
                    authorize(target)
                    authorize(target.deletingLastPathComponent())
                    if let bundle { authorize(bundle) }
                    defer { for url in accesses { url.stopAccessingSecurityScopedResource() } }
                    let timeline = try await state.rehydrateFCPXMLTimeline(projectID: project.id, validatingWith: dtd,
                                                                          authorizingOriginalBundle: bundle)
                    try video.checkOperation(generation)
                    for cut in timeline.spine.compactMap(\.picture) {
                        authorize(try state.sourceURL(assetID: state.clip(id: cut.clipInstanceID).sourceAssetID))
                    }
                    guard !video.hasDraft(in: project.id) else { throw CancellationError() }
                    let current = try state.project(id: project.id)
                    let requested = try RationalTime(ticks: includeHandles ? 1 : 0, timescale: 1)
                    let frozen = try FrozenEditorExport(timeline: timeline, project: current, state: state,
                                                         requestedHandles: requested, lutForRecipe: video.studio.lut(for:))
                    let stage = try FCPXMLReturnBundleStage(destination: target)
                    defer { try? stage.discard() }
                    let job = try state.beginFCPXMLReturnExport(projectID: current.id, expectedRevision: current.revision,
                        plan: frozen.plan, stage: stage, dependencies: frozen.dependencyDigests)
                    video.operationJob = job
                    let render = Task.detached(priority: .userInitiated) { [weak video] in
                        try await frozen.render(in: stage, renderer: renderer, validatingWith: dtd) { [weak video] index, total in
                            Task { @MainActor [weak video] in
                                guard let video, video.operationJob?.jobID == job.jobID else { return }
                                video.status = "Rendering Final Cut replacement \(index) of \(total)…"
                            }
                        }
                    }
                    do {
                        let prepared = try await withTaskCancellationHandler { try await render.value } onCancel: { render.cancel() }
                        try video.checkOperation(generation)
                        try state.completeFCPXMLReturnExport(job, bundle: prepared)
                    } catch {
                        if error is CancellationError || Task.isCancelled { _ = try? state.cancelJob(job) }
                        guard (try? state.finishFailedFCPXMLReturnExport(job, reason: error.localizedDescription)) == .succeeded else {
                            throw error
                        }
                    }
                    video.status = "Returned \(stage.destination.lastPathComponent)"
                }
            }
        } catch {
            issue = error.localizedDescription
        }
    }
}
