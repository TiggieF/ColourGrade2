import AppKit
import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
import UniformTypeIdentifiers

extension Studio {
    func restoreReference() throws {
        guard let project, let coordinator,
              let selection = try coordinator.referenceSelection(projectID: project.id).first else { return }
        reference = try StillMedia.open(coordinator.artifact(digest: selection.imageDigest))
        referenceAssetID = selection.sourceAssetID
        referenceSampleIndex = selection.sampleIndex
        referenceID = selection.id
        facets = Set(selection.facets.compactMap(ReferenceFacet.init(rawValue:)))
        strength = selection.strength
        try makeReferenceImage()
    }

    func saveReferenceOptions() throws {
        guard let project, let coordinator else { return }
        let inputs: [ReferenceInput]
        if let reference, let referenceAssetID {
            guard !facets.isEmpty else { throw ContractError.invalid("Select at least one reference facet.") }
            let png = try StillMedia.encode(reference.rgba, width: reference.width, height: reference.height, preset: .png)
            inputs = [ReferenceInput(id: referenceID, sourceAssetID: referenceAssetID, imagePNG: png,
                                     width: reference.width, height: reference.height,
                                     facets: facets.map(\.rawValue).sorted(), strength: strength, sampleIndex: referenceSampleIndex)]
        } else { inputs = [] }
        _ = try coordinator.setReferenceSelection(projectID: project.id, expectedRevision: project.revision, references: inputs)
        self.project = try coordinator.project(id: project.id)
        candidates = []
    }

    func toggleFacet(_ facet: ReferenceFacet) {
        if facets.contains(facet) {
            guard facets.count > 1 else { return }
            facets.remove(facet)
        } else { facets.insert(facet) }
        perform { _ in try saveReferenceOptions() }
    }

    func removeReference() {
        clearReferenceDisplay()
        if viewerMode == .reference { viewerMode = .result }
        perform { _ in try saveReferenceOptions() }
    }

    func fitSelectedReference() {
        guard let reference else { return }
        fitReference(reference, id: referenceID, label: "Reference match")
    }

    func fitApprovedExample(_ example: ApprovedExampleRecord) {
        guard example.themeID == project?.themeID else { return }
        perform {
            let grade = try StillMedia.open($0.artifact(digest: example.resultPreviewDigest))
            fitReference(grade, id: example.id, label: "Adapt approved look")
        }
    }

    private func fitReference(_ target: StillImage, id: UUID, label: String) {
        guard let recipe, let image = preview, worker != nil else { return }
        perform { _ in
            let current = try refreshScope()
            let source = Self.workerImage("source.rgba", image, role: "source")
            let reference = Self.workerImage("reference.rgba", target, role: "reference")
            let encoded = try CanonicalJSON.encode(recipe)
            var inputs = [source, reference]
            var globalLUT: JSONValue = .null
            if let lookup = try lut(for: recipe) {
                let vertices = WorkerInput(filename: "lut.rgb", bytes: lookup.canonicalVertices,
                                           mediaType: "application/x-themegrade-lut-rgbf32le", role: "source")
                inputs.append(vertices)
                globalLUT = .object([
                    "manifest": try CanonicalJSON.decode(JSONValue.self, from: lookup.manifest),
                    "artifact": vertices.reference
                ])
            }
            let payload: JSONValue = .object([
                "source_image": source.image(width: image.width, height: image.height, profile: .sRGB),
                "reference_image": reference.image(width: target.width, height: target.height, profile: .sRGB),
                "base_recipe": try CanonicalJSON.decode(JSONValue.self, from: encoded),
                "base_recipe_digest": .string(ContentDigest.sha256(encoded)), "reference_id": .uuid(id),
                "options": .object(["allowed_facets": .array(facets.map(\.rawValue).sorted().map(JSONValue.string)),
                                    "strength": .number(strength)]),
                "fit_bounds": .object([:]), "source_time": .object(["ticks": .string("0"), "timescale": .number(1)]),
                "global_lut_vertices": globalLUT
            ])
            launchWorker(method: "reference.fit", scope: current, payload: payload, inputs: inputs,
                         status: "Matching reference…") { [weak self] output, state, bound in
                guard let self, let ops = output["candidate_ops"] else { throw WorkerError.protocolFailure }
                let allowed = Set(self.facets)
                var fitted = recipe
                fitted.globalOps = try CanonicalJSON.decode(OpsV1.self, from: CanonicalJSON.encode(ops))
                try self.assertValidFacets(base: recipe.globalOps, fit: fitted.globalOps, allowed: allowed)
                guard fitted != recipe else { self.status = "The fit kept the current grade."; return }
                // Two independently retained grades share the original recipe, source and comparison frame.
                let a = ProposedGrade(recipe: fitted, label: label)
                let b = ProposedGrade(recipe: recipe, label: "Current treatment")
                let receipt = try state.materializeCandidates(
                    projectID: bound.projectID, expectedRevision: bound.revision, clipID: bound.clipInstanceID,
                    baseGradeID: bound.gradeID, candidates: [a, b], provenance: "deterministic_reference_fit_v1"
                )
                self.candidates = try [a, b].map { item in
                    guard let gradeID = receipt.candidateGrades[item.id] else { throw WorkerError.protocolFailure }
                    return CandidateViewModel(id: item.id, gradeID: gradeID, label: item.label)
                }
                self.candidateBaseID = bound.gradeID
                self.candidateRevision = bound.revision
                self.viewerMode = .result
                self.previewVersion(self.candidates[0].gradeID)
                self.status = "Reference comparison ready"
            }
        }
    }

    func assertValidFacets(base: OpsV1, fit: OpsV1, allowed: Set<ReferenceFacet>) throws {
        let unchanged = [
            allowed.contains(.exposure) || fit.exposureEV == base.exposureEV,
            allowed.contains(.palette) || (fit.warmth == base.warmth && fit.tint == base.tint),
            allowed.contains(.contrast) || fit.contrast == base.contrast,
            allowed.contains(.shadowDepth) || fit.curve[1] == base.curve[1],
            allowed.contains(.highlightSoftness) || fit.curve[3] == base.curve[3],
            allowed.contains(.saturation) || fit.saturation == base.saturation,
            [0, 2, 4].allSatisfy { fit.curve[$0] == base.curve[$0] },
            fit.shadowRGB == base.shadowRGB && fit.highlightRGB == base.highlightRGB
        ]
        guard unchanged.allSatisfy({ $0 }) else { throw WorkerError.protocolFailure }
    }

    func recordedComparison() {
        guard let recipe, let project, let clip else { return }
        perform {
            var gentle = recipe
            gentle.globalOps.contrast = max(0.5, recipe.globalOps.contrast - 0.1)
            var firm = recipe
            firm.globalOps.contrast = min(1.5, recipe.globalOps.contrast + 0.1)
            let a = ProposedGrade(recipe: gentle, label: "Gentler contrast")
            let b = ProposedGrade(recipe: firm, label: "Firmer contrast")
            let receipt = try $0.materializeCandidates(
                projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                baseGradeID: clip.workingGradeID, candidates: [a, b], provenance: "recorded_mock_v1"
            )
            candidates = try [a, b].map {
                guard let id = receipt.candidateGrades[$0.id] else { throw WorkerError.protocolFailure }
                return CandidateViewModel(id: $0.id, gradeID: id, label: $0.label)
            }
            candidateBaseID = clip.workingGradeID
            candidateRevision = project.revision
            viewerMode = .result
            previewVersion(candidates[0].gradeID)
            status = "Recorded demo responses"
        }
    }

    func applyCandidate(_ item: CandidateViewModel) {
        guard let project, let clip, let base = candidateBaseID else { return }
        guard candidateRevision == project.revision, base == clip.workingGradeID else {
            error = "This comparison is based on an earlier edit."
            return
        }
        perform {
            _ = try $0.applyCandidate(projectID: project.id, expectedRevision: project.revision,
                                      clipID: clip.id, baseGradeID: base, gradeID: item.gradeID)
            activeCandidate = nil
            try refreshProject()
            status = "Candidate applied"
        }
    }

    func compare(_ choice: ComparisonChoice) {
        guard candidates.count == 2, let project, let clip else { return }
        perform {
            _ = try $0.recordComparison(projectID: project.id, expectedRevision: project.revision,
                                        clipID: clip.id, leftGradeID: candidates[0].gradeID,
                                        rightGradeID: candidates[1].gradeID, choice: choice,
                                        scope: compareForTheme ? .theme : .shot,
                                        reason: compareReason.isEmpty ? nil : compareReason)
            compareReason = ""
            status = "Comparison recorded"
        }
    }

    func rememberWorking() {
        guard let sample = preview, let recipe, let renderer else { return }
        perform { _ in
            let scope = try refreshScope()
            let source = try StillMedia.encode(sample.rgba, width: sample.width, height: sample.height, preset: .png)
            let rendered = try renderer.render(sample.rgba, width: sample.width, height: sample.height,
                                               recipe: recipe, lut: lut(for: recipe), viewProfile: .sRGB)
            let result = try StillMedia.encode(rendered.rgba, width: sample.width, height: sample.height, preset: .png)
            let item = Self.workerImage("source.rgba", sample, role: "source")
            let payload = JSONValue.object(["image": item.image(width: sample.width, height: sample.height, profile: .sRGB)])
            launchWorker(method: "analysis.describe", scope: scope, payload: payload,
                         inputs: [item], status: "Preparing theme example…") { [weak self] payload, state, bound in
                guard let self, let descriptor = payload["descriptor"] else { throw WorkerError.protocolFailure }
                let update = try state.rememberGrade(projectID: bound.projectID, expectedRevision: bound.revision,
                                                     clipID: bound.clipInstanceID, gradeID: bound.gradeID,
                                                     sourcePreview: source, resultPreview: result,
                                                     descriptor: CanonicalJSON.encode(descriptor))
                try self.refreshProject()
                self.status = update.state == .succeeded ? "Theme updated for future proposals."
                    : "Your feedback is saved. Finish the theme update for this project."
            }
        }
    }

    func dismissRemember() {
        if let pendingRemember { dismissedRememberIDs.insert(pendingRemember.macroID) }
        pendingRemember = nil
    }

    func resumeRemember() {
        guard let pendingRemember, let project, let currentTheme else { return }
        perform { state in
            let resumed = try state.resumeRemember(macroID: pendingRemember.macroID,
                expectedProjectRevision: project.revision, expectedThemeVersionID: currentTheme.currentVersionID)
            try refreshProject()
            refreshExamples()
            status = resumed.state == .succeeded ? "Theme updated for future proposals."
                : "The update is still pending review."
        }
    }

    func refreshExamples() {
        guard let project else { approvedExamples = []; return }
        perform { approvedExamples = try $0.approvedExamples(projectID: project.id) }
    }

    func suggestExamples() {
        guard let sample = preview, let project else { return }
        perform { state in
            let scope = try refreshScope()
            let eligible = try state.approvedExamples(projectID: project.id)
            guard !eligible.isEmpty else { approvedExamples = []; status = "This theme has no approved examples."; return }
            let input = Self.workerImage("source.rgba", sample, role: "source")
            let descriptor = JSONValue.object(["image": input.image(width: sample.width, height: sample.height, profile: .sRGB)])
            let examples: [JSONValue] = try eligible.map { item in
                .object(["approved_example_id": .uuid(item.id), "theme_id": .uuid(item.themeID),
                         "theme_version_id": .uuid(project.themeVersionID), "explicit_theme_approval": .bool(true),
                         "revoked": .bool(false), "available": .bool(true),
                         "descriptor": try CanonicalJSON.decode(JSONValue.self, from: state.artifact(digest: item.descriptorDigest))])
            }
            launchWorker(method: "analysis.describe", scope: scope, payload: descriptor, inputs: [input],
                         status: "Finding theme examples…") { [weak self] result, _, bound in
                guard let self, let query = result["descriptor"] else { throw WorkerError.protocolFailure }
                let payload = JSONValue.object(["query_descriptor": query, "examples": .array(examples),
                                                "selected_example_id": .null])
                let next = WorkerScope(projectID: bound.projectID, revision: bound.revision,
                    sourceAssetID: bound.sourceAssetID, sourceDigest: bound.sourceDigest,
                    clipInstanceID: bound.clipInstanceID, mappingID: bound.mappingID, gradeID: bound.gradeID,
                    themeID: bound.themeID, themeVersionID: bound.themeVersionID)
                self.launchWorker(method: "analysis.retrieve", scope: next, payload: payload, inputs: [],
                                  status: "Ranking approved examples…") { [weak self] ranked, _, _ in
                    guard let self, let matches = ranked["examples"]?.arrayValue else { throw WorkerError.protocolFailure }
                    self.approvedExamples = matches.compactMap { result in
                        guard let id = result["approved_example_id"]?.stringValue else { return nil }
                        return eligible.first { $0.id.uuidString.lowercased() == id }
                    }
                    self.status = self.approvedExamples.isEmpty ? "No eligible approved examples."
                        : "\(self.approvedExamples.count) relevant theme examples"
                }
            }
        }
    }

    func exampleImages(_ example: ApprovedExampleRecord) -> (CGImage?, CGImage?) {
        guard let state = coordinator else { return (nil, nil) }
        func thumbnail(_ digest: String) -> CGImage? {
            guard let image = try? StillMedia.open(state.artifact(digest: digest)) else { return nil }
            return try? StillMedia.displayImage(image.rgba, width: image.width, height: image.height)
        }
        return (thumbnail(example.sourcePreviewDigest), thumbnail(example.resultPreviewDigest))
    }

    func pinTheme(_ id: UUID) {
        guard let project, let item = themes.first(where: { $0.id == id }) else { return }
        perform {
            _ = try $0.pinTheme(projectID: project.id, expectedRevision: project.revision,
                                themeID: id, themeVersionID: item.currentVersionID)
            try refreshProject()
            refreshExamples()
            status = "Theme selected for future proposals."
        }
    }

    func renameTheme(_ item: ThemeRecord, name: String) {
        perform {
            _ = try $0.renameTheme(themeID: item.id, expectedMetadataRevision: item.metadataRevision, name: name)
            refreshLibrary()
        }
    }

    func archiveTheme(_ item: ThemeRecord) {
        perform {
            _ = try $0.archiveTheme(themeID: item.id, expectedMetadataRevision: item.metadataRevision, archived: !item.archived)
            refreshLibrary()
        }
    }

    func duplicateTheme(_ item: ThemeRecord) {
        perform {
            _ = try $0.duplicateTheme(sourceThemeID: item.id, sourceVersionID: item.currentVersionID, name: item.name + " (Rules)")
            refreshLibrary()
            status = "Confirmed rules copied to a new theme"
        }
    }

    func exportStill(_ preset: StillExportPreset, background: [Double]? = nil) {
        guard let recipe, let asset, let renderer, let coordinator else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [preset == .png ? .png : .jpeg]
        panel.nameFieldStringValue = URL(fileURLWithPath: asset.name).deletingPathExtension().lastPathComponent
            + "-graded." + preset.fileExtension
        panel.message = "\(preset.title) · sRGB · \(asset.width) × \(asset.height)"
        panel.chooseWorkspaceURL { [weak self] target in
            guard let self, self.clip?.id == recipe.clipInstanceID else { return }
            perform { state in
                // Freeze the immutable recipe, source binding, dimensions and encoder choices at enqueue.
                let scope = try refreshScope()
                let data = try coordinator.sourceData(assetID: asset.id)
                let source = try StillMedia.open(data, declareSRGB: true)
                let lookup = try lut(for: recipe)
                guard let project, let clip else { return }
                let outputBinding = OutputBinding(preset: preset.rawValue, outputProfile: .sRGB, mediaKind: "still",
                    container: preset == .png ? "png" : "jpeg", contentWidth: source.width, contentHeight: source.height,
                    encodedWidth: source.width, encodedHeight: source.height, alphaPolicy: preset == .png ? "preserve" : "opaque",
                    background: background, imageQuality: preset == .jpeg ? 0.95 : nil, video: .null, audio: .null, frameRate: .null,
                    platform: .object(["bit_depth": .number(preset == .png ? 16 : 8)]))
                let frozen = try NativeExportSnapshot.freeze(state: state, project: project, clip: clip, asset: asset,
                                                              recipe: recipe, output: outputBinding)
                let job = try state.beginJob(projectID: scope.projectID, expectedRevision: scope.revision, method: "export", input: frozen)
                launchNativeStillExport(state: state, ticket: job, filename: target.lastPathComponent, target: target) { staged in
                    let output = try renderer.render(source.rgba, width: source.width, height: source.height,
                                                     recipe: recipe, lut: lookup, viewProfile: .sRGB)
                    try Task.checkCancellation()
                    let bytes = try StillMedia.encode(output.rgba, width: source.width, height: source.height,
                                                      preset: preset, background: background)
                    try StillMedia.publish(bytes, to: staged)
                    return try CanonicalJSON.encode(JSONValue.object([
                        "output_sha256": .string(ContentDigest.sha256(bytes)), "preset_id": .string(preset.rawValue)
                    ]))
                }
            }
        }
    }

    func exportLUT() {
        guard let recipe, let renderer else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ThemeGrade LUT"
        panel.message = "Export a 3D .cube and colour profile manifest in a new folder."
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self, self.clip?.id == recipe.clipInstanceID else { return }
            guard let project, let clip, let asset else { return }
            perform { state in
                let binding = OutputBinding(preset: "lut_cube_global", outputProfile: recipe.outputProfileID,
                    mediaKind: "lut", container: "cube_bundle", contentWidth: nil, contentHeight: nil,
                    encodedWidth: nil, encodedHeight: nil, alphaPolicy: "opaque", background: nil,
                    imageQuality: nil, video: .null, audio: .null, frameRate: .null, platform: .object([:]))
                let snapshot = try NativeExportSnapshot.freeze(state: state, project: project, clip: clip, asset: asset,
                                                               recipe: recipe, output: binding)
                let job = try state.beginJob(projectID: project.id, expectedRevision: project.revision, method: "export", input: snapshot)
                let lookup = try lut(for: recipe)
                launchNativeStillExport(state: state, ticket: job, filename: url.lastPathComponent, target: url) { staged in
                    let output = try renderer.exportCube(recipe: recipe, lut: lookup)
                    try Task.checkCancellation()
                    try StillMedia.publishBundle(["grade.cube": output.cube, "manifest.json": output.manifest], to: staged)
                    return output.manifest
                }
            }
        }
    }

    private func launchNativeStillExport(
        state: ProjectCoordinator, ticket: JobTicket, filename: String, target: URL,
        prepare: @escaping @Sendable (URL) throws -> Data
    ) {
        cancelAnalysis()
        let staged = target.deletingLastPathComponent().appendingPathComponent(".themegrade-" + ticket.jobID.uuidString.lowercased())
        operationID = ticket.jobID
        activeJob = ticket
        status = "Exporting…"
        let work = Task.detached(priority: .userInitiated) { try prepare(staged) }
        currentOperation = Task { [weak self] in
            defer {
                try? FileManager.default.removeItem(at: staged)
                if self?.operationID == ticket.jobID {
                    self?.currentOperation = nil
                    self?.operationID = nil
                    self?.activeJob = nil
                }
            }
            do {
                let receipt = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                guard try state.jobState(ticket) == .running else { throw CancellationError() }
                guard Darwin.renamex_np(staged.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                    throw StillMediaError.exportFailed("Choose an unused export filename.")
                }
                _ = try state.finishJob(ticket, output: receipt)
                self?.status = "Exported " + filename
            } catch {
                _ = try? state.finishJob(ticket, error: error.localizedDescription)
                if !(error is CancellationError) { self?.error = error.localizedDescription }
            }
        }
    }

    private func launchWorker(
        method: String, scope: WorkerScope, payload: JSONValue, inputs: [WorkerInput], status: String,
        completion: @escaping @MainActor (JSONValue, ProjectCoordinator, WorkerScope) throws -> Void
    ) {
        guard let worker, let state = coordinator else { error = WorkerError.unavailable.localizedDescription; return }
        cancelAnalysis()
        do {
            let ticket = try state.beginJob(projectID: scope.projectID, expectedRevision: scope.revision,
                                            method: method, input: CanonicalJSON.encode(payload))
            let frozen = WorkerScope(jobID: ticket.jobID, attemptID: ticket.attemptID, contextID: scope.contextID,
                projectID: scope.projectID, revision: scope.revision, sourceAssetID: scope.sourceAssetID,
                sourceDigest: scope.sourceDigest, clipInstanceID: scope.clipInstanceID, mappingID: scope.mappingID,
                gradeID: scope.gradeID, themeID: scope.themeID, themeVersionID: scope.themeVersionID)
            operationID = ticket.jobID
            activeJob = ticket
            self.status = status
            let background = Task.detached(priority: .userInitiated) {
                try worker.run(method: method, scope: frozen, payload: payload, inputs: inputs)
            }
            currentOperation = Task { [weak self] in
                do {
                    let result = try await withTaskCancellationHandler {
                        try await background.value
                    } onCancel: { background.cancel() }
                    guard let self, self.operationID == ticket.jobID, !Task.isCancelled else {
                        _ = try? state.cancelJob(ticket)
                        _ = try? state.finishJob(ticket)
                        return
                    }
                    try self.assertCurrent(frozen)
                    guard try state.finishJob(ticket, output: CanonicalJSON.encode(result)) == .succeeded else {
                        self.currentOperation = nil
                        self.operationID = nil
                        self.activeJob = nil
                        return
                    }
                    self.currentOperation = nil
                    self.operationID = nil
                    self.activeJob = nil
                    try completion(result, state, frozen)
                } catch {
                    guard let self else { return }
                    _ = try? state.finishJob(ticket, error: error.localizedDescription)
                    guard self.operationID == ticket.jobID || self.operationID == nil else { return }
                    self.currentOperation = nil
                    self.operationID = nil
                    self.activeJob = nil
                    if !(error is CancellationError) { self.error = error.localizedDescription }
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    private static func workerImage(_ name: String, _ sample: StillImage, role: String) -> WorkerInput {
        WorkerInput(filename: name, bytes: sample.floatData, mediaType: "application/x-themegrade-rgbaf32le", role: role)
    }
}
