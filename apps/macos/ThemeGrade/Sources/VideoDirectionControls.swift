import AVFoundation
import CoreGraphics
import SwiftUI
import ThemeGradeCloud
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

struct VideoDirectionControls: View {
    @Bindable var video: VideoStudio
    @Bindable var cloud: CloudSettingsModel
    let region: VideoLocalGradeMask?
    @State private var regionScope: Bool?
    @State private var pickedRegion: RegionPlanningOption?
    @State private var clarification: RegionTargetClarification?
    @State private var authorizeAppearanceLock = false
    @State private var direction = ""
    @State private var requestID: UUID?
    @State private var task: Task<Void, Never>?
    @State private var job: JobTicket?
    @State private var draft: MaterializedDirection?
    @State private var displayedGrade: UUID?
    @State private var previewTask: Task<Void, Never>?
    @State private var disclosure: CloudDisclosure?
    @State private var note = ""
    @State private var liveRequest = false
    @State private var projectBatch: ProjectDirectionBatch?
    @State private var retained: [RetainedProposal] = []

    var body: some View {
        GroupBox("Direction") {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Describe a colour change", text: $direction, axis: .vertical)
                    .lineLimit(2...4)
                    .disabled(task != nil)
                if let project = video.project {
                    Toggle("Allow cloud planning in this project", isOn: Binding(
                        get: { cloud.isAllowed(project: project.id) },
                        set: { cloud.setProject(project.id, allowed: $0) }
                    ))
                }
                Picker("Scope", selection: Binding(
                    get: { usesRegion },
                    set: { useRegion in
                        clearDirectionPreview()
                        regionScope = useRegion
                        clarification = nil
                        if useRegion && selectedRegion == nil { showRegionOptions() }
                    }
                )) {
                    Text(video.scope == .shot ? "Selected shot" : "Selected clip range").tag(false)
                    Text("Region").tag(true)
                }
                .disabled(task != nil)
                if usesRegion {
                    if let selectedRegion {
                        HStack {
                            Text(selectedRegion.label).font(.caption)
                            Button("Choose Region…") { showRegionOptions() }.font(.caption).disabled(task != nil)
                        }
                        Toggle("Allow an appearance lock", isOn: $authorizeAppearanceLock)
                            .disabled(task != nil)
                        if authorizeAppearanceLock {
                            Text("An appearance lock preserves this region’s full colour from the saved grade.")
                                .font(.caption).foregroundStyle(Desk.muted)
                        }
                    } else if clarification == nil {
                        Button("Choose Reviewed Region…") { showRegionOptions() }.disabled(task != nil)
                    }
                }
                if let clarification {
                    Text(clarification.question).font(.caption)
                    ForEach(clarification.options) { option in
                        Button(option.label) {
                            clearDirectionPreview()
                            pickedRegion = option
                            regionScope = true
                            self.clarification = nil
                            note = ""
                        }
                    }
                }
                if let project = video.project, cloud.canPropose(project: project.id) {
                    Text("Generate sends your instruction, the grade you’re working on, small previews of the chosen frames and references, and related theme examples to Anthropic.")
                        .font(.caption)
                        .foregroundStyle(Desk.muted)
                } else {
                    Text("Enable and verify a model in Settings to generate live proposals. The recorded demo works offline.")
                        .font(.caption)
                        .foregroundStyle(Desk.muted)
                }
                HStack {
                    Button("Generate") { launch(live: true) }
                        .disabled(!canGenerate)
                    Button("Recorded Demo") { launch(live: false) }
                        .disabled(!video.canUseSource || task != nil)
                    if task != nil {
                        Button("Cancel") { cancel() }
                        WorkspaceActivityIndicator().accessibilityLabel("Preparing a direction proposal")
                    }
                }
                if !note.isEmpty { Text(note).font(.caption) }
                if let disclosure {
                    DisclosureGroup("Cloud request disclosure") {
                        Text("\(disclosure.images.count) sRGB previews, \(disclosure.includedExampleIDs.count) approved pairs. Model: \(disclosure.configuredModelID).")
                        Text(disclosure.textCategories.map { $0.replacingOccurrences(of: "_", with: " ") }
                            .joined(separator: ", "))
                    }
                    .font(.caption)
                }
                DisclosureGroup("Previous comparisons") {
                    ForEach(retained) { proposal in
                        if proposal.baseGradeID != video.clip?.workingGradeID {
                            Text("Based on an earlier edit").font(.caption).foregroundStyle(Desk.muted)
                        }
                        ForEach(proposal.grades, id: \.id) { entry in
                            Button(entry.label + " · View separately") { previewRetained(entry) }
                                .disabled(!video.canUseSource)
                        }
                    }
                }
                if let draft {
                    let span = "frames \(draft.seed.first + 1)–\(draft.seed.end)"
                    Text(draft.seed.region.map { "\($0.target.label) · \(span)" } ?? "Proposal interval: \(span)")
                        .font(.caption)
                        .foregroundStyle(Desk.muted)
                    ForEach(draft.candidates) { candidate in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(candidate.label).font(.subheadline.weight(.medium))
                            Text(candidate.summary).font(.caption).foregroundStyle(Desk.muted)
                            HStack {
                                Button(displayedGrade == candidate.gradeID ? "Show Working" : "Preview") {
                                    preview(candidate.gradeID, in: draft)
                                }.disabled(!video.canUseSource)
                                Button("Apply") { apply(candidate.gradeID, from: draft) }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $projectBatch) { batch in
            ProjectBatchReview(video: video, request: batch)
        }
        .onAppear { refreshRetained() }
        .onChange(of: video.clip?.id) { _, _ in
            cancel(label: "")
            previewTask?.cancel()
            draft = nil
            disclosure = nil
            displayedGrade = nil
            regionScope = nil
            pickedRegion = nil
            clarification = nil
            authorizeAppearanceLock = false
            refreshRetained()
        }
        .onChange(of: region?.manifestDigest) { _, _ in
            if usesRegion || draft?.seed.region != nil {
                if task != nil { cancel(label: "The selected region changed.") }
                clearDirectionPreview()
            }
            pickedRegion = nil
            clarification = nil
            authorizeAppearanceLock = false
        }
        .onChange(of: video.sample) { _, _ in
            previewTask?.cancel()
            displayedGrade = nil
            clarification = nil
            if let frame = video.manualMaskFrame, let pickedRegion,
               !(pickedRegion.sourceRange.start <= frame.pts && frame.pts < pickedRegion.sourceRange.end) {
                self.pickedRegion = nil
                authorizeAppearanceLock = false
            }
        }
        .onChange(of: video.project.map { cloud.canPropose(project: $0.id) } ?? false) { _, ready in
            if !ready && liveRequest { cancel(label: "Cloud planning is offline. The working grade is unchanged.") }
        }
        .onDisappear {
            cancel(label: "")
            previewTask?.cancel()
        }
    }

    private var selectedRegion: VideoLocalGradeMask? {
        if let pickedRegion {
            return VideoLocalGradeMask(label: pickedRegion.label, manifestDigest: pickedRegion.maskRevisionDigest,
                                       sourceRange: pickedRegion.sourceRange)
        }
        return region
    }

    private var usesRegion: Bool { regionScope ?? (selectedRegion != nil) }

    private func clearDirectionPreview() {
        previewTask?.cancel()
        if displayedGrade != nil { video.seek(video.sample) }
        displayedGrade = nil
        draft = nil
    }

    private func showRegionOptions() {
        guard let project = video.project, let state = video.studio.coordinator,
              let frame = video.manualMaskFrame else {
            clarification = RegionTargetClarification(options: [])
            return
        }
        do { clarification = try state.reviewedRegionPlanningOptions(projectID: project.id, frame: frame) }
        catch { note = error.localizedDescription }
    }

    private var canGenerate: Bool {
        guard let project = video.project else { return false }
        return task == nil && video.canUseSource && cloud.canPropose(project: project.id)
            && !direction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private struct DirectionSeed: Sendable {
        let project: ProjectRecord
        let clip: ClipRecord
        let video: VideoSource
        let recipe: RecipeV1
        let range: RationalRange
        let first: Int
        let end: Int
        let selectedSample: Int
        let instruction: String
        let scope: CloudPlanningSnapshot.Scope
        let instructionID: UUID
        let region: FrozenRegionPlanning?
        let requestsAppearanceLock: Bool
    }

    private struct Choice: Identifiable {
        let id: UUID
        let gradeID: UUID
        let label: String
        let summary: String
    }

    private struct MaterializedDirection {
        let seed: DirectionSeed
        let candidates: [Choice]
    }

    private func launch(live: Bool) {
        guard video.canUseSource, let source = video.source, let recipe = video.recipe, let clip = video.clip,
              let project = video.project, let state = video.studio.coordinator, task == nil,
              !live || canGenerate else { return }
        video.stop()
        video.issue = nil
        disclosure = nil
        draft = nil
        displayedGrade = nil
        do {
            let samples = source.frameIndex.samples
            let current = video.sample
            let isShot = video.scope == .shot
            let cuts = video.cuts.sorted()
            var left = isShot ? cuts.last(where: { $0 <= current }) ?? 0 : video.rangeStart
            var right = isShot ? cuts.first(where: { $0 > current }) ?? samples.count : (video.rangeEnd ?? samples.count)
            guard samples.indices.contains(left), samples.indices.contains(current),
                  left < right, right <= samples.count, left <= current, current < right else {
                throw CloudPlannerError.invalidScope
            }
            var end = try right == samples.count ? RationalTime(source.frameIndex.coverage.end) : samples[right].pts
            let regionRequest = usesRegion || (live && regionScope == nil && RegionDirection.requiresTarget(direction))
            let regionScopeChoice = regionRequest ? selectedRegion : nil
            if regionRequest {
                regionScope = true
                guard let regionScopeChoice else { showRegionOptions(); return }
                let clipRange = try state.clipSourceRange(clipID: clip.id)
                let start = max(samples[left].pts, regionScopeChoice.sourceRange.start, clipRange.start)
                end = min(end, regionScopeChoice.sourceRange.end, clipRange.end)
                guard start <= samples[current].pts, samples[current].pts < end,
                      let first = samples.indices.first(where: { samples[$0].pts == start }) else {
                    showRegionOptions()
                    return
                }
                left = first
                right = samples[left...].firstIndex(where: { $0.pts >= end }) ?? samples.count
            }
            let range = try RationalRange(start: samples[left].pts, end: end)
            let scope: CloudPlanningSnapshot.Scope = regionRequest ? .region : (isShot ? .shot : .project)
            let recordedInstruction: String
            if regionRequest {
                recordedInstruction = authorizeAppearanceLock ? "Recorded demo: keep the selected region unchanged."
                    : "Recorded demo: brighten the selected region."
            } else {
                recordedInstruction = "Recorded demo: gentler contrast."
            }
            let instruction = live ? direction : recordedInstruction
            let event = try state.recordInstruction(
                projectID: project.id, expectedRevision: project.revision, clipID: clip.id, text: instruction,
                scope: regionRequest ? .region : (isShot ? .shot : .project),
                region: regionScopeChoice.map { (maskRevisionDigest: $0.manifestDigest, sourceRange: range) }
            )
            guard let instructionID = event.feedbackID else { throw CloudPlannerError.invalidScope }
            try video.studio.refreshProject(choose: clip.id)
            guard let refreshed = video.studio.project, let selected = video.studio.clip,
                  selected.workingGradeID == clip.workingGradeID, selected.mappingID == clip.mappingID else {
                throw CloudPlannerError.invalidScope
            }
            video.clip = selected
            let frozenRegion = try regionScopeChoice.map {
                try state.regionPlanningScope(projectID: refreshed.id, expectedRevision: refreshed.revision,
                    clipID: selected.id, baseGradeID: selected.workingGradeID, maskRevisionDigest: $0.manifestDigest,
                    sourceRange: range, allowAppearanceLock: authorizeAppearanceLock, userFeedbackID: instructionID)
            }
            let seed = DirectionSeed(project: refreshed, clip: selected, video: source, recipe: recipe, range: range,
                                     first: left, end: right, selectedSample: current, instruction: instruction,
                                     scope: scope, instructionID: instructionID, region: frozenRegion,
                                     requestsAppearanceLock: authorizeAppearanceLock)
            let id = UUIDv7.make()
            requestID = id
            liveRequest = live
            note = live ? "Preparing bounded preview frames…" : "Recorded demo — no AI inference."
            task = Task {
                await request(seed, state: state, live: live, id: id)
            }
        } catch { video.issue = error.localizedDescription }
    }

    private func request(_ seed: DirectionSeed, state: ProjectCoordinator, live: Bool, id: UUID) async {
        var ticket: JobTicket?
        defer {
            if requestID == id {
                requestID = nil
                task = nil
                job = nil
                liveRequest = false
            }
        }
        do {
            let candidates: [ProposedGrade]
            let summaries: [UUID: String]
            let provenance: String
            var regionCandidates: [RegionPlannerCandidate] = []
            let proposalID = seed.region?.proposalID ?? UUIDv7.make()
            let frozen = seed.recipe.resolved(at: seed.video.frameIndex.samples[seed.selectedSample].pts)
            if live {
                let snapshot = try await buildSnapshot(seed, state: state, frozen: frozen, proposalID: proposalID)
                try Task.checkCancellation()
                try check(seed, state: state)
                let manifest = try cloud.disclosure(snapshot)
                disclosure = manifest
                note = "Waiting for the verified model…"
                let input = try CanonicalJSON.encode(Self.jobInput(seed, disclosure: manifest))
                let currentJob = try state.beginJob(projectID: seed.project.id, expectedRevision: seed.project.revision,
                                                    method: "planner.propose", input: input)
                ticket = currentJob
                job = currentJob
                let result = try await cloud.propose(snapshot) { response in
                    if seed.region == nil { _ = try Self.candidates(response, seed: seed, frozen: frozen) }
                }
                try Task.checkCancellation()
                try check(seed, state: state)
                let output = try CanonicalJSON.encode(JSONValue.object([
                    "proposal": result.proposal, "resolved_model_id": .string(result.resolvedModelID),
                    "configured_model_id": .string(result.configuredModelID), "api_version": .string(result.apiVersion),
                    "parser_version": .string(result.parserVersion), "response_sha256": .string(result.responseSHA256),
                    "provider_request_id": result.providerRequestID.map(JSONValue.string) ?? .null,
                    "local_request_id": .uuid(result.localRequestID), "context_sha256": .string(result.disclosure.contextDigest)
                ]))
                guard try state.finishJob(currentJob, output: output) == .succeeded else {
                    throw CancellationError()
                }
                ticket = nil
                switch result.proposal["status"]?.stringValue {
                case "no_change":
                    note = result.proposal["explanation"]?.stringValue ?? "The model recommends keeping the current grade."
                    return
                case "needs_input":
                    note = result.proposal["needs_input"]?["question"]?.stringValue ?? "Clarify the requested change."
                    return
                default:
                    break
                }
                if seed.region != nil {
                    regionCandidates = try snapshot.scope.regionCandidates(result.proposal)
                    candidates = []
                    summaries = Self.regionSummaries(result.proposal, candidates: regionCandidates)
                } else {
                    (candidates, summaries) = try Self.candidates(result.proposal, seed: seed, frozen: frozen)
                }
                provenance = CloudCapabilityRecord.adapterID
            } else if let region = seed.region {
                let recorded = try Self.recordedRegionCandidate(region, requestLock: seed.requestsAppearanceLock)
                candidates = []
                regionCandidates = [recorded]
                summaries = [recorded.id: seed.requestsAppearanceLock
                    ? "Preserve the selected region’s complete appearance from the saved grade."
                    : "Set exposure to +0.5 EV within the reviewed mask."]
                provenance = "recorded_mock_v1"
            } else {
                var next = frozen.globalOps
                next.contrast = max(0.5, next.contrast - 0.15)
                guard next != frozen.globalOps else {
                    note = "Recorded demo: contrast is already at the lower bound."
                    return
                }
                let recipe = try seed.recipe.replacing(seed.range, with: next,
                                                       sampleTimes: seed.video.frameIndex.samples.map(\.pts))
                let recorded = ProposedGrade(recipe: recipe, label: "Gentler contrast")
                candidates = [recorded]
                summaries = [recorded.id: "Compare a lower-contrast treatment over the selected interval."]
                provenance = "recorded_mock_v1"
            }
            try Task.checkCancellation()
            try check(seed, state: state)
            let receipt: CommandReceipt
            let presentation: [(id: UUID, label: String)]
            if let region = seed.region {
                receipt = try state.materializeRegionCandidates(scope: region, candidates: regionCandidates, provenance: provenance)
                presentation = regionCandidates.map { ($0.id, $0.label) }
            } else {
                guard !candidates.isEmpty else { note = "The proposal kept the current grade."; return }
                receipt = try state.materializeCandidates(
                    projectID: seed.project.id, expectedRevision: seed.project.revision, clipID: seed.clip.id,
                    baseGradeID: seed.clip.workingGradeID, candidates: candidates, provenance: provenance, commandID: proposalID
                )
                presentation = candidates.map { ($0.id, $0.label) }
            }
            let choices = try presentation.map { item in
                guard let gradeID = receipt.candidateGrades[item.id] else { throw CloudPlannerError.invalidProposal }
                return Choice(id: item.id, gradeID: gradeID, label: item.label, summary: summaries[item.id] ?? "")
            }
            draft = MaterializedDirection(seed: seed, candidates: choices)
            refreshRetained()
            note = live ? "Review proposed changes before applying." : "Recorded demo — no AI inference."
        } catch is CancellationError {
            if let ticket {
                _ = try? state.cancelJob(ticket)
                _ = try? state.finishJob(ticket)
            }
            if requestID == id { note = "Request cancelled. The working grade is unchanged." }
        } catch {
            if let ticket { _ = try? state.finishJob(ticket, error: error.localizedDescription) }
            if requestID == id {
                if let conflict = error as? AppearanceLockError, case .localChange = conflict, let region = seed.region {
                    note = "\(region.target.label) overlaps a protected region. Choose another region or use Unlock Appearance."
                } else {
                    note = error.localizedDescription
                }
            }
        }
    }

    private func buildSnapshot(
        _ seed: DirectionSeed, state: ProjectCoordinator, frozen: RecipeV1, proposalID: UUID
    ) async throws -> CloudPlanningSnapshot {
        guard let renderer = video.studio.renderer, let configuration = cloud.configuration else {
            throw CloudPlannerError.capabilityUnverified
        }
        let rangeLength = seed.end - seed.first
        let positions = Set([0.0, 0.25, 0.5, 0.75, 1].map { seed.first + Int($0 * Double(rangeLength - 1)) })
            .union([seed.selectedSample]).sorted()
        let worker = video.studio.worker
        let approvedRecords = try state.approvedExamples(themeID: seed.project.themeID, versionID: seed.project.themeVersionID)
        let records = try seed.project.activeReferenceSelectionID.map {
            try state.referenceSelection(projectID: seed.project.id, versionID: $0)
        } ?? []
        let references = try records.map { reference in
            let image = try StillMedia.open(state.artifact(digest: reference.imageDigest)).preview(maxEdge: configuration.maximumImageLongEdge)
            let display = try StillMedia.displayImage(image.rgba, width: image.width, height: image.height)
            return try CloudReferenceFrame(
                image: CloudProxyImage(id: reference.id, pixels: display, maximumLongEdge: configuration.maximumImageLongEdge,
                                       sourceTime: reference.sourceTime),
                facets: reference.facets, strength: reference.strength
            )
        }
        let contextID = seed.region?.contextID ?? UUIDv7.make()
        let workerScope = WorkerScope(contextID: contextID, projectID: seed.project.id, revision: seed.project.revision,
                                      sourceAssetID: seed.clip.sourceAssetID, sourceDigest: seed.video.sha256,
                                      clipInstanceID: seed.clip.id, mappingID: seed.clip.mappingID, gradeID: seed.clip.workingGradeID,
                                      themeID: seed.project.themeID, themeVersionID: seed.project.themeVersionID,
                                      sourceRange: seed.range)
        let work = Task.detached(priority: .userInitiated) {
            try await Self.prepareFrames(seed, positions: positions, renderer: renderer, configuration: configuration)
        }
        let frames = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()

        let descriptors: [JSONValue] = approvedRecords.compactMap { item in
            guard let bytes = try? state.artifact(digest: item.descriptorDigest),
                  let descriptor = try? CanonicalJSON.decode(JSONValue.self, from: bytes) else { return nil }
            return .object([
                "approved_example_id": .uuid(item.id), "theme_id": .uuid(item.themeID),
                "theme_version_id": .uuid(seed.project.themeVersionID), "explicit_theme_approval": .bool(true),
                "revoked": .bool(false), "available": .bool(true), "descriptor": descriptor
            ])
        }
        let selection: ([UUID], String?)
        if let worker {
            let describe = Task.detached(priority: .userInitiated) {
                let result = try worker.run(method: "analysis.describe", scope: workerScope,
                                            payload: .object(["images": .array(frames.descriptorImages)]), inputs: frames.inputs)
                guard let query = result["descriptor"] else { throw WorkerError.protocolFailure }
                guard !descriptors.isEmpty else { return ([UUID](), query["source_mean_luminance_class"]?.stringValue) }
                let reply = try worker.run(method: "analysis.retrieve", scope: workerScope,
                                           payload: .object(["query_descriptor": query, "examples": .array(descriptors),
                                                             "selected_example_id": .null]))
                let ids = reply["examples"]?.arrayValue?.compactMap {
                    $0["approved_example_id"]?.stringValue.flatMap(UUID.init(uuidString:))
                } ?? []
                return (ids, query["source_mean_luminance_class"]?.stringValue)
            }
            selection = try await withTaskCancellationHandler { try await describe.value } onCancel: { describe.cancel() }
        } else {
            selection = ([], nil)
        }

        try Task.checkCancellation()
        try check(seed, state: state)
        let pairs: [CloudExamplePair] = try selection.0.compactMap { id in
            guard let item = approvedRecords.first(where: { $0.id == id }) else { return nil }
            func load(_ digest: String) throws -> CloudProxyImage {
                let image = try StillMedia.open(state.artifact(digest: digest)).preview(maxEdge: configuration.maximumImageLongEdge)
                return try CloudProxyImage(id: UUIDv7.make(),
                    pixels: StillMedia.displayImage(image.rgba, width: image.width, height: image.height),
                    maximumLongEdge: configuration.maximumImageLongEdge)
            }
            return try CloudExamplePair(exampleID: id, themeID: item.themeID, themeVersionID: seed.project.themeVersionID,
                                        source: load(item.sourcePreviewDigest), result: load(item.resultPreviewDigest))
        }
        let rules = try state.themeRules(themeID: seed.project.themeID, versionID: seed.project.themeVersionID).filter { rule in
            (rule.input.mediaKind == nil || rule.input.mediaKind == "video")
                && (rule.input.sourceProfileID == nil || rule.input.sourceProfileID == seed.recipe.inputProfileID)
                && (rule.input.luminance == nil || rule.input.luminance == selection.1)
                && rule.input.tags.isEmpty
        }
        let rulesText = rules.map { rule -> String in
            let facts = rule.input
            if let path = facts.parameterPath, let comparison = facts.constraintOperator, let value = facts.constraintValue {
                return "\(rule.id.uuidString.lowercased()): \(facts.preference) [\(path) \(comparison) \(value)]"
            }
            return "\(rule.id.uuidString.lowercased()): \(facts.preference)"
        }
        guard rulesText.count <= 64, rulesText.allSatisfy({ $0.utf8.count <= 2000 }) else {
            throw CloudPlannerError.requestTooLarge
        }
        let scope = try CloudProposalScope(
            contextID: contextID, projectID: seed.project.id, projectRevision: seed.project.revision,
            sourceAssetID: seed.clip.sourceAssetID, clipInstanceID: seed.clip.id, clipMappingVersionID: seed.clip.mappingID,
            baseGradeVersionID: seed.clip.workingGradeID, themeID: seed.project.themeID, themeVersionID: seed.project.themeVersionID,
            proposalID: proposalID, candidateIDs: seed.region?.candidateIDs ?? (0..<3).map { _ in UUIDv7.make() },
            approvedExampleIDs: Set(pairs.map(\.exampleID)), evidenceIDs: Set(pairs.map(\.exampleID) + rules.map(\.id)),
            regionTarget: seed.region?.target
        )
        var history = try state.feedback(projectID: seed.project.id).reversed().compactMap { event -> String? in
            guard event.kind == "user_utterance", event.id != seed.instructionID, event.themeID == seed.project.themeID,
                  let gradeID = event.gradeID, try state.grade(id: gradeID).clipID == seed.clip.id else { return nil }
            let payload = try CanonicalJSON.decode(JSONValue.self, from: state.artifact(digest: event.payloadDigest))
            return payload["text"]?.stringValue
        }.prefix(6).reversed().map { $0 }
        while history.reduce(0, { $0 + $1.count }) > 12_000 { history.removeFirst() }
        return try CloudPlanningSnapshot(
            scope: scope, instruction: seed.instruction, requestedScope: seed.scope,
            recipe: seed.region == nil ? frozen : seed.recipe, sourceRange: seed.range,
            representativeFrames: frames.previews, selectedReferences: references, rankedExamples: pairs,
            confirmedRules: rulesText, recentClipTurns: history, sourceSHA256: seed.video.sha256,
            referenceSelectionVersionID: seed.project.activeReferenceSelectionID, userFeedbackID: seed.instructionID
        )
    }

    private struct DirectionFrames: Sendable {
        let previews: [CloudProxyImage]
        let inputs: [WorkerInput]
        let descriptorImages: [JSONValue]
    }

    private nonisolated static func prepareFrames(
        _ seed: DirectionSeed, positions: [Int], renderer: ColorRenderer, configuration: CloudPlannerConfiguration
    ) async throws -> DirectionFrames {
        var frames = [CloudProxyImage]()
        var inputs = [WorkerInput]()
        var images = [JSONValue]()
        for index in positions {
            try Task.checkCancellation()
            let expected = seed.video.frameIndex.samples[index]
            let pixels = try await decodeFrame(seed.video, at: expected.time)
            let proxy = VideoMedia.preview(pixels, source: seed.video, maxEdge: configuration.maximumImageLongEdge)
            let neutral = RecipeV1(sourceAssetID: seed.clip.sourceAssetID, clipInstanceID: seed.clip.id, inputProfileID: .rec709)
            let output = try renderer.render(proxy.rgba, width: proxy.width, height: proxy.height, recipe: neutral, viewProfile: .sRGB)
            let display = try StillMedia.displayImage(output.rgba, width: proxy.width, height: proxy.height)
            frames.append(try CloudProxyImage(id: UUIDv7.make(), pixels: display, maximumLongEdge: configuration.maximumImageLongEdge,
                                              sourceTime: expected.pts))
            let input = WorkerInput(filename: "frame-\(index).rgba", bytes: proxy.floatData,
                                    mediaType: "application/x-themegrade-rgbaf32le", role: "source")
            inputs.append(input)
            if case var .object(fields) = input.image(width: proxy.width, height: proxy.height, profile: .rec709) {
                fields["source_time"] = try CanonicalJSON.value(expected.pts)
                images.append(.object(fields))
            }
        }
        return DirectionFrames(previews: frames, inputs: inputs, descriptorImages: images)
    }

    private nonisolated static func decodeFrame(_ source: VideoSource, at time: CMTime) async throws -> [Float] {
        let frames = try await VideoMedia.openFrameSource(source, startingAt: time)
        while let frame = try frames.frame() {
            try Task.checkCancellation()
            if frame.pts < time { continue }
            if frame.pts == time { return frame.rgba }
            break
        }
        throw CloudPlannerError.invalidProxy
    }

    private nonisolated static func candidates(
        _ proposal: JSONValue, seed: DirectionSeed, frozen: RecipeV1
    ) throws -> ([ProposedGrade], [UUID: String]) {
        guard let list = proposal["candidates"]?.arrayValue else { throw CloudPlannerError.invalidProposal }
        var output = [ProposedGrade]()
        var summaries = [UUID: String]()
        for item in list {
            guard let rawID = item["candidate_id"]?.stringValue, let id = UUID(uuidString: rawID),
                  let label = item["label"]?.stringValue, let edits = item["edits"]?.arrayValue,
                  let rationale = item["rationale"]?["summary"]?.stringValue else {
                throw CloudPlannerError.invalidProposal
            }
            var ops = frozen.globalOps
            for edit in edits {
                switch edit["edit_type"]?.stringValue {
                case "select_reference": continue
                case "set_global_parameter": try apply(edit, to: &ops)
                default: throw CloudPlannerError.invalidProposal
                }
            }
            try ops.validated()
            if ops != frozen.globalOps {
                let augmented = try seed.recipe.replacing(seed.range, with: ops, sampleTimes: seed.video.frameIndex.samples.map(\.pts))
                output.append(ProposedGrade(id: id, recipe: augmented, label: label))
                summaries[id] = rationale
            }
        }
        return (output, summaries)
    }

    private nonisolated static func apply(_ edit: JSONValue, to ops: inout OpsV1) throws {
        guard let path = edit["path"]?.stringValue.flatMap(CloudGradeParameter.init(rawValue:)),
              let value = edit["value"] else { throw CloudPlannerError.invalidProposal }
        try path.set(value, on: &ops)
    }

    private nonisolated static func regionSummaries(
        _ proposal: JSONValue, candidates: [RegionPlannerCandidate]
    ) -> [UUID: String] {
        var summaries = [UUID: String]()
        for (candidate, item) in zip(candidates, proposal["candidates"]?.arrayValue ?? []) {
            let summary = item["rationale"]?["summary"]?.stringValue ?? ""
            let requestsLock = candidate.edits.contains { edit in
                if case .requestAppearanceLock = edit { return true }
                return false
            }
            summaries[candidate.id] = requestsLock ? "Appearance lock from the saved grade. " + summary : summary
        }
        return summaries
    }

    private nonisolated static func recordedRegionCandidate(
        _ region: FrozenRegionPlanning, requestLock: Bool
    ) throws -> RegionPlannerCandidate {
        guard let id = region.candidateIDs.first else { throw CloudPlannerError.invalidScope }
        let target = region.target
        if requestLock {
            guard let baseline = target.baselineGradeVersionID else {
                throw PersistenceError.invalid("This grade already has the maximum number of appearance locks.")
            }
            return RegionPlannerCandidate(id: id, label: "Keep region unchanged", edits: [
                .requestAppearanceLock(maskTrackID: target.maskTrackID, maskRevisionDigest: target.maskRevisionDigest,
                                       sourceRange: target.sourceRange, baselineGradeVersionID: baseline)
            ])
        }
        let edit: RegionPlannerEdit
        if let layerID = target.editableLayerIDs.first {
            edit = .setLocalParameter(layerID: layerID, parameter: .exposure, value: .number(0.5))
        } else if let layerID = target.newLayerID {
            edit = .addLocalLayer(layerID: layerID, maskTrackID: target.maskTrackID, maskRevisionDigest: target.maskRevisionDigest,
                                  sourceRange: target.sourceRange, opacity: 1, ops: OpsV1(exposureEV: 0.5))
        } else {
            throw PersistenceError.invalid("This grade has no available layer for the selected region.")
        }
        return RegionPlannerCandidate(id: id, label: "Brighter region", edits: [edit])
    }

    private nonisolated static func jobInput(_ seed: DirectionSeed, disclosure: CloudDisclosure) throws -> JSONValue {
        .object([
            "schema_version": .string("1.0.0"), "context_sha256": .string(disclosure.contextDigest),
            "source_sha256": .string(seed.video.sha256), "source_range": try CanonicalJSON.value(seed.range),
            "clip_mapping_version_id": .uuid(seed.clip.mappingID), "clip_instance_id": .uuid(seed.clip.id),
            "base_grade_version_id": .uuid(seed.clip.workingGradeID), "theme_version_id": .uuid(seed.project.themeVersionID),
            "instruction_feedback_id": .uuid(seed.instructionID),
            "configured_model_id": .string(disclosure.configuredModelID),
            "text_categories": .array(disclosure.textCategories.map(JSONValue.string)),
            "images": .array(disclosure.images.map {
                .object(["id": .uuid($0.id), "sha256": .string($0.sha256), "width": .number(Double($0.width)),
                         "height": .number(Double($0.height)), "category": .string($0.category),
                         "source_time": $0.sourceTime.map { .object(["ticks": .string(String($0.ticks)),
                                                                    "timescale": .number(Double($0.timescale))]) } ?? .null])
            }),
            "included_example_ids": .array(disclosure.includedExampleIDs.map(JSONValue.uuid)),
            "omitted_example_ids": .array(disclosure.omittedExampleIDs.map(JSONValue.uuid))
        ])
    }

    private func check(_ seed: DirectionSeed, state: ProjectCoordinator) throws {
        let latest = try state.project(id: seed.project.id)
        let clip = try state.clip(id: seed.clip.id)
        guard video.project?.id == latest.id, video.clip?.id == clip.id, latest.revision == seed.project.revision,
              latest.themeID == seed.project.themeID, latest.themeVersionID == seed.project.themeVersionID,
              clip.workingGradeID == seed.clip.workingGradeID, clip.mappingID == seed.clip.mappingID,
              clip.sourceAssetID == seed.clip.sourceAssetID, video.source?.sha256 == seed.video.sha256 else {
            throw PersistenceError.stale(expected: seed.project.revision, actual: latest.revision)
        }
    }

    private func preview(_ grade: UUID, in draft: MaterializedDirection) {
        guard video.canUseSource, let state = video.studio.coordinator, let renderer = video.studio.renderer,
              let source = video.source else { return }
        video.stop()
        previewTask?.cancel()
        do {
            try check(draft.seed, state: state)
            if displayedGrade == grade {
                displayedGrade = nil
                video.seek(video.sample)
                return
            }
            guard source.frameIndex.samples.indices.contains(video.sample),
                  draft.seed.first <= video.sample, video.sample < draft.seed.end else {
                note = "Move to a previewed frame inside the proposal’s scope."
                return
            }
            let sample = video.sample
            let indexed = source.frameIndex.samples[sample]
            let recipe = try state.recipe(gradeID: grade).resolved(at: indexed.pts)
            let lut = try video.studio.lut(for: recipe)
            let spatial = recipe.hasSpatialEdits ? try state.previewLocalGrade(gradeID: grade) : nil
            let generation = video.focusGeneration
            let sourcePixels = video.inspectSourcePixels
            video.frameTask?.cancel()
            let render = Task.detached(priority: .userInitiated) {
                let pixels = try await Self.decodeFrame(source, at: indexed.time)
                return try VideoStudio.renderPreview(pixels, source: source, recipe: recipe, renderer: renderer, lut: lut,
                                                     sourcePixels: sourcePixels, frame: indexed, localGrade: spatial)
            }
            previewTask = Task {
                do {
                    let result = try await withTaskCancellationHandler { try await render.value } onCancel: { render.cancel() }
                    try Task.checkCancellation()
                    try check(draft.seed, state: state)
                    guard video.sample == sample, video.focusGeneration == generation else { return }
                    video.display(result)
                    video.previewMode = .result
                    displayedGrade = grade
                } catch is CancellationError {
                } catch { note = error.localizedDescription }
            }
        } catch { note = error.localizedDescription }
    }

    private func apply(_ grade: UUID, from draft: MaterializedDirection) {
        guard let state = video.studio.coordinator else { return }
        previewTask?.cancel()
        do {
            try check(draft.seed, state: state)
            if draft.seed.scope == .project {
                let time = draft.seed.video.frameIndex.samples[draft.seed.selectedSample].pts
                let before = draft.seed.recipe.resolved(at: time)
                let after = try state.recipe(gradeID: grade).resolved(at: time)
                guard before.globalLUT == after.globalLUT else {
                    note = "Review LUT changes on the individual source clip."
                    return
                }
                projectBatch = ProjectDirectionBatch(projectID: draft.seed.project.id,
                    revision: draft.seed.project.revision, originatingClip: draft.seed.clip.id,
                    originatingRange: draft.seed.range, before: before.globalOps, after: after.globalOps)
                return
            }
            _ = try state.applyCandidate(projectID: draft.seed.project.id, expectedRevision: draft.seed.project.revision,
                                         clipID: draft.seed.clip.id, baseGradeID: draft.seed.clip.workingGradeID, gradeID: grade)
            try video.studio.refreshProject(choose: draft.seed.clip.id)
            video.clip = video.studio.clip
            video.recipe = video.studio.recipe
            video.seek(video.sample)
            self.draft = nil
            displayedGrade = nil
            note = "Applied to the selected interval. Theme evidence was not changed."
        } catch { note = error.localizedDescription }
    }

    private func refreshRetained() {
        guard let project = video.project, let clip = video.clip, let state = video.studio.coordinator else {
            retained = []
            return
        }
        do { retained = try state.proposals(projectID: project.id, clipID: clip.id) }
        catch { note = error.localizedDescription }
    }

    private func previewRetained(_ grade: GradeRecord) {
        guard video.canUseSource, let state = video.studio.coordinator, let source = video.source,
              let renderer = video.studio.renderer,
              grade.clipID == video.clip?.id, grade.mappingID == video.clip?.mappingID,
              source.frameIndex.samples.indices.contains(video.sample) else { return }
        previewTask?.cancel()
        video.stop()
        video.frameTask?.cancel()
        let index = video.sample
        let sample = source.frameIndex.samples[index]
        let generation = video.focusGeneration
        let sourcePixels = video.inspectSourcePixels
        do {
            let recipe = try state.recipe(gradeID: grade.id).resolved(at: sample.pts)
            let lookup = try video.studio.lut(for: recipe)
            let spatial = recipe.hasSpatialEdits ? try state.previewLocalGrade(gradeID: grade.id) : nil
            let task = Task.detached(priority: .userInitiated) {
                let pixels = try await Self.decodeFrame(source, at: sample.time)
                return try VideoStudio.renderPreview(pixels, source: source, recipe: recipe, renderer: renderer, lut: lookup,
                                                     sourcePixels: sourcePixels, frame: sample, localGrade: spatial)
            }
            previewTask = Task {
                do {
                    let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                    guard !Task.isCancelled, video.sample == index, video.clip?.id == grade.clipID,
                          video.focusGeneration == generation else { return }
                    video.display(result)
                    displayedGrade = grade.id
                    note = "Viewing an immutable historical comparison."
                } catch is CancellationError {
                } catch { note = error.localizedDescription }
            }
        } catch { note = error.localizedDescription }
    }

    private func cancel(label: String = "Request cancelled. The working grade is unchanged.") {
        guard task != nil else { return }
        if let job { _ = try? video.studio.coordinator?.cancelJob(job) }
        task?.cancel()
        requestID = nil
        task = nil
        job = nil
        liveRequest = false
        note = label
    }
}
