import AppKit
import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
import UniformTypeIdentifiers

typealias AnalysisRunner = @Sendable (WorkerScope, JSONValue, [WorkerInput]) throws -> JSONValue

enum ReferenceFitVersion: String, Sendable {
    case baseline = "deterministic_reference_fit_v1"
    case enhanced = "deterministic_reference_fit_v2"

    func candidate(from result: JSONValue) throws -> OpsV1 {
        guard let ops = result["candidate_ops"],
              self == .baseline || (result["fit_version"] == .string(rawValue) && result["fit_status"]?.stringValue != nil)
        else { throw WorkerError.protocolFailure }
        return try CanonicalJSON.decode(OpsV1.self, from: CanonicalJSON.encode(ops))
    }

    func noChangeMessage(for result: JSONValue) -> String {
        if result["fit_status"]?.stringValue == "kept_base_weak_evidence" {
            return "The reference has too little comparable colour information. Try a different frame or select fewer aspects."
        }
        return "The reference fit kept the current grade."
    }
}

extension Studio {
    func restoreReference() throws {
        guard let project, let coordinator, let version = project.activeReferenceSelectionID else {
            clearReferenceDisplay()
            return
        }
        let selection = try coordinator.referenceSelection(projectID: project.id, versionID: version)
        guard let primary = selection.first else {
            clearReferenceDisplay()
            return
        }
        let image = try StillMedia.open(coordinator.artifact(digest: primary.imageDigest))
        let display = try StillMedia.displayImage(image.rgba, width: image.width, height: image.height)
        selectedReferences = selection
        reference = image
        referenceImage = display
        facets = Set(primary.facets.compactMap(ReferenceFacet.init(rawValue:)))
        strength = primary.strength
    }

    func saveReferenceOptions() throws {
        guard let project, let coordinator, let primaryReference else { return }
        do {
            let inputs = try selectedReferences.map { reference in
                let primary = reference.id == primaryReference.id
                return ReferenceInput(id: reference.id, sourceAssetID: reference.sourceAssetID,
                                      imagePNG: try coordinator.artifact(digest: reference.imageDigest),
                                      width: reference.width, height: reference.height,
                                      facets: primary ? facets.map(\.rawValue).sorted() : reference.facets,
                                      strength: primary ? strength : reference.strength,
                                      sampleIndex: reference.sampleIndex)
            }
            _ = try coordinator.setReferenceSelection(projectID: project.id, expectedRevision: project.revision,
                                                       references: inputs)
            try refreshSavedReference()
        } catch {
            facets = Set(primaryReference.facets.compactMap(ReferenceFacet.init(rawValue:)))
            strength = primaryReference.strength
            throw error
        }
    }

    func refreshSavedReference() throws {
        guard let project, let coordinator else { return }
        self.project = try coordinator.project(id: project.id)
        try restoreReference()
        let showingComparison = candidates.contains { $0.gradeID == activeCandidate }
        resetComparison()
        if showingComparison {
            if pendingStillRegionFit == nil { stagedStillRegionFit = nil }
            cancelDraft()
        } else if pendingStillRegionFit == nil {
            discardStillRegionFit()
        }
    }

    func toggleFacet(_ facet: ReferenceFacet) {
        if facets.contains(facet) {
            guard facets.count > 1 else { return }
            facets.remove(facet)
        } else { facets.insert(facet) }
        perform { _ in try saveReferenceOptions() }
    }

    func removeReference() {
        guard let project else { return }
        perform { state in
            _ = try state.setReferenceSelection(projectID: project.id, expectedRevision: project.revision, references: [])
            try refreshSavedReference()
            if viewerMode == .reference { viewerMode = .result }
        }
    }

    var canFitStillReference: Bool { photo != nil && draft == nil && !isBusy }

    func fitSelectedReference(version: ReferenceFitVersion = .baseline) {
        guard let reference, let primaryReference else { return }
        fitReference(reference, id: primaryReference.id, label: "Reference match", version: version)
    }

    func fitApprovedExample(_ example: ApprovedExampleRecord) {
        guard let project else { return }
        perform {
            guard try $0.approvedExamples(projectID: project.id).contains(example) else {
                throw ContractError.invalid("Choose an approved example from the pinned theme version.")
            }
            let grade = try StillMedia.open($0.artifact(digest: example.resultPreviewDigest))
            fitReference(grade, id: example.id, label: "Adapt approved look")
        }
    }

    private func fitReference(_ target: StillImage, id: UUID, label: String,
                              version requested: ReferenceFitVersion = .baseline) {
        guard canFitStillReference, let recipe, let image = preview, worker != nil else { return }
        let allowed = facets
        let version: ReferenceFitVersion = allowed.contains(.shadowColour) || recipe.hasSpatialEdits ? .enhanced : requested
        perform { state in
            let current = try refreshScope()
            let range = try state.clipSourceRange(clipID: current.clipInstanceID)
            let time = range.start
            let spatial = try recipe.hasSpatialEdits
                ? state.freezeLocalGrade(gradeID: current.gradeID, sourceRange: range)
                : nil
            let prepared = try ReferenceFitRegion.prepare(sample: image, resolved: recipe, time: time, sampleIndex: 0, plan: spatial)
            let source = WorkerInput(filename: "source.rgba", bytes: prepared.rgba,
                                     mediaType: "application/x-themegrade-rgbaf32le", role: "source")
            let reference = Self.workerImage("reference.rgba", target, role: "reference")
            let encoded = try CanonicalJSON.encode(prepared.recipe)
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
            var fields: [String: JSONValue] = [
                "source_image": source.image(width: image.width, height: image.height, profile: .sRGB),
                "reference_image": reference.image(width: target.width, height: target.height, profile: .sRGB),
                "base_recipe": try CanonicalJSON.decode(JSONValue.self, from: encoded),
                "base_recipe_digest": .string(ContentDigest.sha256(encoded)), "reference_id": .uuid(id),
                "options": .object(["allowed_facets": .array(allowed.map(\.rawValue).sorted().map(JSONValue.string)),
                                    "strength": .number(strength)]),
                "fit_bounds": .object([:]), "source_time": try CanonicalJSON.value(time),
                "global_lut_vertices": globalLUT
            ]
            if version == .enhanced { fields["fit_version"] = .string(version.rawValue) }
            launchWorker(method: "reference.fit", scope: current, payload: .object(fields), inputs: inputs,
                         status: "Matching reference…") { [weak self] output, state, _ in
                guard let self else { return }
                var fitted = recipe
                fitted.globalOps = try version.candidate(from: output)
                try self.assertValidFacets(base: recipe.globalOps, fit: fitted.globalOps, allowed: allowed)
                guard fitted != recipe else { self.status = version.noChangeMessage(for: output); return }
                let fit = ProposedGrade(recipe: fitted, label: label)
                let current = ProposedGrade(recipe: recipe, label: "Current treatment")
                try self.prepareStillComparison([fit, current], provenance: version.rawValue, state: state,
                                                referenceFacetsByCandidate: [fit.id: allowed])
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
            allowed.contains(.shadowColour) || fit.shadowRGB == base.shadowRGB,
            fit.highlightRGB == base.highlightRGB
        ]
        guard unchanged.allSatisfy({ $0 }) else { throw WorkerError.protocolFailure }
    }

    func rememberWorking() {
        guard let sample = preview, let recipe, let renderer, let clip else { return }
        perform { _ in
            let scope = try refreshScope()
            let source = try StillMedia.encode(sample.rgba, width: sample.width, height: sample.height, preset: .png)
            let rendered = try StillGradeFramePlan.render(sample, recipe: recipe, lut: lut(for: recipe),
                renderer: renderer, plan: stillPreviewPlan(for: recipe, gradeID: clip.workingGradeID))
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
            status = resumed.state == .succeeded ? "Theme updated for future proposals."
                : "The update is still pending review."
        }
    }

    func refreshExamples() {
        clearApprovedExampleReplay()
        relevantOutcomeIDs = nil
        approvedOutcomes = []
        guard let project else { return }
        perform { approvedOutcomes = try $0.approvedOutcomeDetails(themeID: project.themeID, versionID: project.themeVersionID) }
    }

    func suggestExamples() {
        guard let sample = preview, let project else { return }
        perform { state in
            let scope = try refreshScope()
            let eligible = try state.approvedExamples(projectID: project.id)
            guard !eligible.isEmpty else { status = "This theme has no approved examples."; return }
            let input = Self.workerImage("source.rgba", sample, role: "source")
            let descriptor = JSONValue.object(["image": input.image(width: sample.width, height: sample.height, profile: .sRGB)])
            let examples: [JSONValue] = eligible.compactMap { item in
                guard let bytes = try? state.artifact(digest: item.descriptorDigest),
                      let facts = try? CanonicalJSON.decode(JSONValue.self, from: bytes),
                      facts["extractor_version"]?.stringValue == "tg-source-descriptor-1",
                      (try? state.artifact(digest: item.resultPreviewDigest)) != nil,
                      (try? state.artifact(digest: item.sourcePreviewDigest)) != nil,
                      (try? state.recipe(gradeID: item.gradeID)) != nil else { return nil }
                return .object(["approved_example_id": .uuid(item.id), "theme_id": .uuid(item.themeID),
                                "theme_version_id": .uuid(project.themeVersionID), "explicit_theme_approval": .bool(true),
                                "revoked": .bool(false), "available": .bool(true), "descriptor": facts])
            }
            guard !examples.isEmpty else {
                relevantOutcomeIDs = []
                status = "No eligible approved examples."
                return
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
                    let ids = matches.compactMap { $0["approved_example_id"]?.stringValue.flatMap(UUID.init(uuidString:)) }
                    self.relevantOutcomeIDs = ids
                    self.status = ids.isEmpty ? "No eligible approved examples." : "\(ids.count) relevant theme examples"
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
        guard let recipe, let asset, renderer != nil, coordinator != nil else { return }
        do {
            try NativeCapabilities.requireExport(preset: preset.rawValue)
        } catch {
            self.error = error.localizedDescription
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [preset == .png ? .png : .jpeg]
        panel.nameFieldStringValue = URL(fileURLWithPath: asset.name).deletingPathExtension().lastPathComponent
            + "-graded." + preset.fileExtension
        panel.message = "\(preset.title) · sRGB · \(asset.width) × \(asset.height)"
        panel.chooseWorkspaceURL { [weak self] target in
            guard let self, self.clip?.id == recipe.clipInstanceID else { return }
            guard self.recipe == recipe else {
                self.error = ContractError.invalid("Export grade and source bindings disagree.").localizedDescription
                return
            }
            self.exportStill(preset, to: target, background: background)
        }
    }

    func exportStill(
        _ preset: StillExportPreset, to target: URL, background: [Double]? = nil,
        beforePublication: (@MainActor (URL) throws -> Void)? = nil
    ) {
        guard let recipe, let asset, let renderer, let project, let clip else { return }
        perform { state in
            try Self.requireUnusedExportDestination(target)
            // Freeze the immutable recipe, source binding, dimensions and encoder choices at enqueue.
            let data = try state.sourceData(assetID: asset.id)
            let source = try StillMedia.open(data, declareSRGB: true)
            let lookup = try lut(for: recipe)
            var outputBinding = OutputBinding(preset: preset.rawValue, outputProfile: .sRGB, mediaKind: "still",
                container: preset == .png ? "png" : "jpeg", contentWidth: source.width, contentHeight: source.height,
                encodedWidth: source.width, encodedHeight: source.height, alphaPolicy: preset == .png ? "preserve" : "opaque",
                background: background, imageQuality: preset == .jpeg ? 0.95 : nil, video: .null, audio: .null, frameRate: .null,
                platform: .object(["bit_depth": .number(preset == .png ? 16 : 8)]))
            let token = UUIDv7.make()
            if recipe.hasSpatialEdits { outputBinding.sourceRange = try state.clipSourceRange(clipID: clip.id) }
            let export = try NativeExportSnapshot.prepare(state: state, project: project, clip: clip, asset: asset,
                                                           recipe: recipe, output: outputBinding, destinationToken: token)
            let localPlan = outputBinding.sourceRange.flatMap { range in
                export.localGrade.map { StillGradeFramePlan(grade: $0, time: range.start) }
            }
            let job = try state.beginStillExport(projectID: project.id, expectedRevision: project.revision,
                                                  snapshot: export.snapshot, destination: target, destinationToken: token)
            try launchNativeStillExport(state: state, ticket: job, target: target, beforePublication: beforePublication) { staged in
                let output = try StillGradeFramePlan.render(source, recipe: recipe, lut: lookup, renderer: renderer,
                                                            plan: localPlan)
                try Task.checkCancellation()
                let bytes = try StillMedia.encode(output.rgba, width: source.width, height: source.height,
                                                  preset: preset, background: background)
                try Task.checkCancellation()
                // The staging lease owns this private file. The coordinator verifies and flushes it before rename.
                try bytes.write(to: staged, options: .withoutOverwriting)
                return ContentDigest.sha256(bytes)
            }
        }
    }

    func exportLUT() {
        guard let recipe, renderer != nil else { return }
        do {
            try NativeCapabilities.requireExport(preset: "lut_cube_global")
        } catch {
            self.error = error.localizedDescription
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ThemeGrade LUT"
        panel.message = "Export a 3D .cube and colour profile manifest in a new folder."
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self, self.clip?.id == recipe.clipInstanceID else { return }
            guard self.recipe == recipe else {
                self.error = ContractError.invalid("Export grade and source bindings disagree.").localizedDescription
                return
            }
            self.exportLUT(to: url)
        }
    }

    func exportLUT(to target: URL) {
        guard let recipe, let renderer, let project, let clip, let asset else { return }
        perform { state in
            let binding = OutputBinding(preset: "lut_cube_global", outputProfile: recipe.outputProfileID,
                mediaKind: "lut", container: "cube_bundle", contentWidth: nil, contentHeight: nil,
                encodedWidth: nil, encodedHeight: nil, alphaPolicy: "opaque", background: nil,
                imageQuality: nil, video: .null, audio: .null, frameRate: .null, platform: .object([:]))
            let lookup = try lut(for: recipe)
            let token = UUIDv7.make()
            let snapshot = try NativeExportSnapshot.freeze(state: state, project: project, clip: clip, asset: asset,
                                                           recipe: recipe, output: binding, destinationToken: token)
            let job = try state.beginLUTExport(projectID: project.id, expectedRevision: project.revision, snapshot: snapshot,
                                                destination: target, destinationToken: token)
            try launchNativeLUTExport(state: state, ticket: job, target: target) {
                try renderer.exportCube(recipe: recipe, lut: lookup)
            }
        }
    }

    private static func requireUnusedExportDestination(_ target: URL) throws {
        guard target.isFileURL else { throw StillMediaError.exportFailed("Choose a local export destination.") }
        var entry = stat()
        guard lstat(target.path, &entry) != 0 else {
            throw StillMediaError.exportFailed("Choose an unused export filename.")
        }
        guard errno == ENOENT else {
            throw StillMediaError.exportFailed("The export destination could not be inspected.")
        }
    }

    private func launchNativeStillExport(
        state: ProjectCoordinator, ticket: JobTicket, target: URL,
        beforePublication: (@MainActor (URL) throws -> Void)? = nil,
        prepare: @escaping @Sendable (URL) throws -> String
    ) throws {
        let staged: URL
        do {
            staged = try state.reserveStillStage(ticket)
        } catch {
            _ = try? state.failStillExport(ticket, reason: error.localizedDescription)
            throw error
        }
        runNativeExport(ticket: ticket, target: target, staged: staged, beforePublication: beforePublication,
                        prepare: prepare, publish: { digest in
            try state.completeStillExport(ticket, outputSHA256: digest)
        }, fail: { issue in
            try state.failStillExport(ticket, reason: issue.localizedDescription)
        })
    }

    private func launchNativeLUTExport(
        state: ProjectCoordinator, ticket: JobTicket, target: URL,
        prepare: @escaping @Sendable () throws -> CubeExport
    ) throws {
        let staged: URL
        do {
            staged = try state.reserveLUTStage(ticket)
        } catch {
            _ = try? state.failLUTExport(ticket, reason: error.localizedDescription)
            throw error
        }
        runNativeExport(ticket: ticket, target: target, staged: staged, prepare: { _ in try prepare() }, publish: { output in
            try state.completeLUTExport(ticket, cube: output.cube, manifest: output.manifest)
        }, fail: { issue in
            try state.failLUTExport(ticket, reason: issue.localizedDescription)
        })
    }

    private func runNativeExport<Prepared: Sendable>(
        ticket: JobTicket, target: URL, staged: URL, beforePublication: (@MainActor (URL) throws -> Void)? = nil,
        prepare: @escaping @Sendable (URL) throws -> Prepared, publish: @escaping (Prepared) throws -> Void,
        fail: @escaping (Error) throws -> JobState
    ) {
        cancelAnalysis()
        operationID = ticket.jobID
        activeJob = ticket
        status = "Exporting…"
        let work = Task.detached(priority: .userInitiated) { try prepare(staged) }
        currentOperation = Task { [weak self] in
            defer {
                if self?.operationID == ticket.jobID {
                    self?.currentOperation = nil
                    self?.operationID = nil
                    self?.activeJob = nil
                }
            }
            do {
                let prepared = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try Task.checkCancellation()
                try beforePublication?(staged)
                try Task.checkCancellation()
                try publish(prepared)
                self?.status = "Exported " + target.lastPathComponent
            } catch {
                if (try? fail(error)) == .succeeded {
                    self?.status = "Exported " + target.lastPathComponent
                } else if !(error is CancellationError) {
                    self?.error = error.localizedDescription
                }
            }
        }
    }

    func launchWorker(
        method: String, scope: WorkerScope, payload: JSONValue, inputs: [WorkerInput], status: String,
        run: AnalysisRunner? = nil,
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
                gradeID: scope.gradeID, themeID: scope.themeID, themeVersionID: scope.themeVersionID,
                sourceRange: scope.sourceRange)
            operationID = ticket.jobID
            activeJob = ticket
            self.status = status
            let background = Task.detached(priority: .userInitiated) {
                if let run { return try run(frozen, payload, inputs) }
                return try worker.run(method: method, scope: frozen, payload: payload, inputs: inputs)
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
