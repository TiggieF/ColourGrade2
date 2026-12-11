import AppKit
import Foundation
import Observation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
import UniformTypeIdentifiers

@MainActor
@Observable
final class Studio {
    let root: URL
    let coordinator: ProjectCoordinator?
    let renderer: ColorRenderer?
    let worker: WorkerClient?

    var projects: [ProjectRecord] = []
    var themes: [ThemeRecord] = []
    var clips: [ClipRecord] = []
    var finalCutTimeline: ImportedFCPXMLTimeline?
    var finalCutAudioBundles: [UUID: URL] = [:]
    var versions: [GradeRecord] = []
    var project: ProjectRecord?
    var clip: ClipRecord?
    var asset: AssetRecord?
    var recipe: RecipeV1?
    var draft: RecipeV1?
    var photo: StillImage?
    var preview: StillImage?
    private let previewRenderer = PreviewRenderer()
    private var previewTask: Task<Void, Never>?
    private var previewGeneration = UUID()
    private let synchronousVerification: Bool
    var originalImage: CGImage?
    var resultImage: CGImage?
    var referenceImage: CGImage?
    var approvedExampleImage: CGImage?
    var reference: StillImage?
    var selectedReferences: [SelectedReferenceRecord] = []
    var primaryReference: SelectedReferenceRecord? { selectedReferences.first }
    var fullResolution = false
    var bypass = false
    var comparisonPosition = 0.5
    var viewerMode: ViewerMode = .result
    var status = ""
    var linkingExternalOriginal = false
    private var activeRelinkTarget: RelinkTarget?
    var error: String?
    var currentOperation: Task<Void, Never>?
    var operationID: UUID?
    var profileRequest: (url: URL, reference: Bool, referenceProject: ProjectRecord?)?
    var facets = Set(ReferenceInput.allFacets.compactMap(ReferenceFacet.init(rawValue:)))
    var strength = 1.0
    var comparisonRequest: StillComparisonRequest?
    var comparisonSelection: ComparisonSelection?
    var comparisonTurn = ComparisonTurn()
    var comparisonPending = false
    var approvedOutcomes: [ApprovedOutcomeDetails] = []
    var relevantOutcomeIDs: [UUID]?
    var pendingRemember: RememberResult?
    var dismissedRememberIDs = Set<UUID>()
    var activeJob: JobTicket?
    var activeCandidate: UUID?
    @ObservationIgnored var stillPreviewGrade: (id: UUID, plan: FrozenLocalGrade)?
    var stillRegionMarks = StillRegionMarks()
    var stagedStillRegionFit: StillRegionFit?
    var compareReason = ""
    var compareForTheme = false
    var diagnosticCounts = ""

    enum ViewerMode: String, CaseIterable, Identifiable {
        case result = "Result", original = "Original", split = "Split", reference = "Reference"
        case approvedExample = "Approved Example"
        var id: String { rawValue }
    }

    struct CandidateViewModel: Identifiable {
        var id: UUID
        var gradeID: UUID
        var label: String
    }

    convenience init(
        root: URL? = nil,
        acquireMetalRenderer: () throws -> ColorRenderer = { try ColorRenderer(backend: .metal) }
    ) {
        self.init(root: root, persistenceFault: nil, acquireMetalRenderer: acquireMetalRenderer)
    }

    init(root: URL?, persistenceFault: ((PersistenceCheckpoint) throws -> Void)?,
         acquireMetalRenderer: () throws -> ColorRenderer) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ThemeGrade", isDirectory: true)
        self.root = base
        synchronousVerification = root != nil
        renderer = (try? acquireMetalRenderer()) ?? (try? ColorRenderer(backend: .cpu))
        worker = WorkerClient(root: base.appendingPathComponent("AnalysisStaging", isDirectory: true), appBundle: .main)
        do { coordinator = try ProjectCoordinator(root: base, faultInjector: persistenceFault) }
        catch { coordinator = nil; self.error = error.localizedDescription }
        refreshLibrary()
        if let active = projects.first { selectProject(active.id) }
    }

    var renderBackend: RenderBackend? { renderer?.backend }
    var renderBackendLabel: String {
        switch renderBackend {
        case .metal: "Metal"
        case .cpu: "CPU"
        case nil: "Unavailable"
        }
    }

    var visibleOps: OpsV1 { (draft ?? recipe)?.globalOps ?? .identity }
    var isBusy: Bool { currentOperation != nil }
    var currentTheme: ThemeRecord? { themes.first { $0.id == project?.themeID } }
    var workingVersion: GradeRecord? { versions.first { $0.id == clip?.workingGradeID } }

    func perform(_ action: (ProjectCoordinator) throws -> Void) {
        guard let coordinator else { return }
        do { try action(coordinator) }
        catch { self.error = error.localizedDescription }
    }

    func refreshLibrary() {
        perform { state in
            projects = try state.projects()
            themes = try state.themes(includeArchived: true)
        }
    }

    func refreshProject(choose clipID: UUID? = nil) throws {
        guard let state = coordinator, let projectID = project?.id else { return }
        let previousPin = project?.themeVersionID
        project = try state.project(id: projectID)
        if project?.themeVersionID != previousPin { refreshExamples() }
        pendingRemember = try state.pendingRemember(projectID: projectID).first { !dismissedRememberIDs.contains($0.macroID) }
        clips = try state.clips(projectID: projectID)
        finalCutTimeline = try state.importedFCPXMLTimeline(projectID: projectID)
        let selected = clipID ?? clip?.id
        let firstTimelineClip = finalCutTimeline?.items.compactMap(\.clipInstanceID).first
        if let selection = clips.first(where: { $0.id == selected }) ??
            clips.first(where: { $0.id == firstTimelineClip }) ?? clips.first {
            try loadClip(selection)
        } else {
            clearClip()
        }
        refreshLibrary()
    }

    func clearClip() {
        previewTask?.cancel()
        previewGeneration = UUID()
        clip = nil
        asset = nil
        recipe = nil
        draft = nil
        photo = nil
        preview = nil
        versions = []
        originalImage = nil
        resultImage = nil
        clearApprovedExampleReplay()
        activeCandidate = nil
        resetComparison()
    }

    func selectProject(_ id: UUID) {
        cancelAnalysis()
        perform {
            clearClip()
            clearReferenceDisplay()
            finalCutTimeline = nil
            project = try $0.project(id: id)
            refreshExamples()
            try refreshProject()
            try restoreReference()
        }
    }

    func selectClip(_ id: UUID) {
        cancelAnalysis()
        guard let item = clips.first(where: { $0.id == id }) else { return }
        if clip?.id != item.id { relevantOutcomeIDs = nil }
        perform { _ in try loadClip(item) }
    }

    private func loadClip(_ item: ClipRecord) throws {
        guard let coordinator else { return }
        let changed = item.id != clip?.id
        if changed {
            clearApprovedExampleReplay()
            viewerMode = .result
            stillPreviewGrade = nil
            stagedStillRegionFit = nil
        }
        clip = item
        draft = nil
        activeCandidate = nil
        versions = try coordinator.grades(clipID: item.id)
        recipe = try coordinator.recipe(gradeID: item.workingGradeID)
        let record = try coordinator.asset(id: item.sourceAssetID)
        asset = record
        if let project, let comparisonRequest,
           comparisonRequest.binding != StillComparisonRequest.Binding(project: project, clip: item, sourceDigest: record.sha256) {
            resetComparison()
        }
        if record.mediaKind == .video {
            previewTask?.cancel()
            previewGeneration = UUID()
            photo = nil
            preview = nil
            resultImage = nil
            originalImage = nil
            return
        }
        if changed || photo?.sourceDigest != record.sha256 {
            photo = nil
            preview = nil
            resultImage = nil
            originalImage = nil
            let still = try StillMedia.open(coordinator.sourceData(assetID: item.sourceAssetID), declareSRGB: true)
            guard still.sourceDigest == record.sha256 else { throw ContractError.invalid("The source file has changed.") }
            photo = still
            preview = still.preview()
        }
        try renderViewer()
    }

    func createProject(_ name: String, themeID: UUID? = nil) {
        perform {
            let selected = themeID ?? themes.first(where: { !$0.archived })?.id
            let theme = try selected ?? $0.createTheme(name: "Untitled Theme").id
            let created = try $0.createProject(name: name, themeID: theme)
            selectProject(created.id)
            status = "Project created"
        }
    }

    func createTheme(_ name: String) {
        perform {
            _ = try $0.createTheme(name: name)
            refreshLibrary()
            status = "Theme created"
        }
    }

    func pickStill(asReference: Bool = false) {
        let referenceProject = asReference ? project : nil
        if asReference && referenceProject == nil { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff]
        panel.allowsMultipleSelection = false
        panel.message = asReference ? "Choose a reference still." : "Choose a still to grade."
        panel.chooseWorkspaceURL { [weak self] url in
            self?.importStill(url, asReference: asReference, expectedReferenceProject: referenceProject)
        }
    }

    func importStill(_ url: URL, asReference: Bool = false, declareSRGB: Bool = false,
                     expectedReferenceProject: ProjectRecord? = nil) {
        guard let coordinator else { return }
        let referenceProject = asReference ? expectedReferenceProject ?? project : nil
        do {
            if let referenceProject, project != referenceProject {
                throw ContractError.invalid("The project changed. Choose the reference photo again.")
            }
            let imported = try NativeCapabilities.openStillForImport(url, declareSRGB: declareSRGB)
            if project == nil { createProject(url.deletingPathExtension().lastPathComponent) }
            guard let project else { return }
            let input = StillAssetInput(url: url, width: imported.width, height: imported.height,
                                        profile: .sRGB, orientation: imported.orientation,
                                        managed: url.deletingLastPathComponent() == root,
                                        declaredProfile: imported.profileWasDeclared, expectedSourceDigest: imported.sourceDigest)
            if asReference {
                let preview = imported.preview()
                let png = try StillMedia.encode(preview.rgba, width: preview.width, height: preview.height, preset: .png)
                let selection = ReferenceInput(sourceAssetID: input.id, imagePNG: png, width: preview.width,
                                               height: preview.height, facets: facets.map(\.rawValue).sorted(),
                                               strength: strength)
                _ = try coordinator.importReference(projectID: project.id, expectedRevision: project.revision, asset: input)
                _ = try coordinator.setReferenceSelection(projectID: project.id, expectedRevision: project.revision,
                                                          references: [selection])
                try refreshSavedReference()
                status = "Reference selected"
            } else {
                let identity = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
                _ = try coordinator.importStill(projectID: project.id, expectedRevision: project.revision,
                                                asset: input, recipe: identity)
                try refreshProject(choose: input.clipID)
                status = "Imported \(url.lastPathComponent)"
            }
        } catch StillMediaError.needsProfile {
            profileRequest = (url, asReference, referenceProject)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func openSample() {
        guard let sample = Bundle.main.url(forResource: "tagged_srgb_2x2", withExtension: "png", subdirectory: "Fixtures")
                ?? Bundle.main.url(forResource: "sample", withExtension: "png") else {
            error = "The bundled sample is unavailable."
            return
        }
        importStill(sample)
    }

    func relink(onCompletion: @escaping @MainActor () -> Void = {}) {
        guard !linkingExternalOriginal, let target = relinkTarget else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = target.mediaKind == .video ? [.movie] : [.png, .jpeg, .tiff]
        panel.message = "Locate the original file. Its full content hash must match."
        panel.chooseWorkspaceURL { [weak self] url in
            self?.relink(to: url, target: target, onCompletion: onCompletion)
        }
    }

    var isRelinkingCurrentSource: Bool {
        guard let activeRelinkTarget else { return false }
        return activeRelinkTarget == relinkTarget
    }

    @discardableResult
    func relink(to url: URL, onCompletion: @escaping @MainActor () -> Void = {}) -> Task<Void, Never>? {
        guard let target = relinkTarget else { return nil }
        return relink(to: url, target: target, onCompletion: onCompletion)
    }

    fileprivate struct RelinkTarget: Equatable, Sendable {
        let projectID: UUID
        let revision: Int64
        let clipID: UUID
        let assetID: UUID
        let mediaKind: MediaKind
    }

    private var relinkTarget: RelinkTarget? {
        guard let project, let clip, let asset, clip.sourceAssetID == asset.id else { return nil }
        return RelinkTarget(projectID: project.id, revision: project.revision, clipID: clip.id,
                            assetID: asset.id, mediaKind: asset.mediaKind)
    }

    // The original coordinator serializes source lookup and relink publication under its library maintenance lock.
    struct SourceLibrary: @unchecked Sendable {
        private let coordinator: ProjectCoordinator

        init(_ coordinator: ProjectCoordinator) { self.coordinator = coordinator }

        func inspectVideo(assetID: UUID, expectedDigest: String) async throws -> VideoSource {
            let url = try coordinator.sourceURL(assetID: assetID)
            return try await VideoMedia.inspect(url, expectedManagedDigest: expectedDigest)
        }

        func freezeLocalGrade(gradeID: UUID, sourceRange: RationalRange) throws -> FrozenLocalGrade {
            try coordinator.freezeLocalGrade(gradeID: gradeID, sourceRange: sourceRange)
        }

        func savedPreviewMaxEdge(digest: String) throws -> Int {
            let preview = try StillMedia.open(coordinator.artifact(digest: digest))
            return max(preview.width, preview.height)
        }

        fileprivate func relink(to url: URL, target: RelinkTarget) throws -> Result<(photo: StillImage, preview: StillImage)?, Error> {
            _ = try coordinator.relinkAsset(projectID: target.projectID, expectedRevision: target.revision,
                                            assetID: target.assetID, url: url)
            guard target.mediaKind == .still else { return .success(nil) }
            return Result {
                let still = try StillMedia.open(coordinator.sourceData(assetID: target.assetID), declareSRGB: true)
                return (still, still.preview())
            }
        }
    }

    @discardableResult
    private func relink(to url: URL, target: RelinkTarget, onCompletion: @escaping @MainActor () -> Void)
        -> Task<Void, Never>? {
        guard !linkingExternalOriginal, relinkTarget == target, let coordinator else { return nil }
        let library = SourceLibrary(coordinator)
        activeRelinkTarget = target
        linkingExternalOriginal = true
        error = nil
        return Task { [weak self] in
            defer {
                self?.activeRelinkTarget = nil
                self?.linkingExternalOriginal = false
            }
            let work = Task.detached(priority: .userInitiated) { try library.relink(to: url, target: target) }
            do {
                let reopened = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                guard let self, self.relinkTarget == target, !Task.isCancelled else { return }
                do {
                    if let still = try reopened.get() {
                        self.photo = still.photo
                        self.preview = still.preview
                    }
                    try self.refreshProject(choose: target.clipID)
                    self.status = "Source relinked"
                    onCompletion()
                } catch {
                    self.error = "The source was relinked. The workspace could not reopen it. \(error.localizedDescription)"
                }
            } catch {
                guard let self, self.relinkTarget == target, !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }

    func edit(_ update: (inout OpsV1) -> Void) {
        guard var next = draft ?? recipe else { return }
        update(&next.globalOps)
        do {
            try next.validated()
            cancelReferenceFit(for: next)
            draft = next
            bypass = false
            activeCandidate = nil
            if viewerMode == .original || viewerMode == .reference || viewerMode == .approvedExample { viewerMode = .result }
            try renderViewer()
        } catch { self.error = error.localizedDescription }
    }

    func commitDraft(label: String = "Manual adjustment") {
        guard let draft, let current = recipe else { return }
        self.draft = nil
        if draft == current { return }
        commit(draft, label: label)
    }

    func commit(_ proposed: RecipeV1, label: String) {
        guard let project, let clip else { return }
        perform {
            _ = try $0.commitManualGrade(projectID: project.id, expectedRevision: project.revision,
                                         clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: proposed, label: label)
            try refreshProject()
            status = "Grade saved"
        }
    }

    func cancelDraft() {
        guard draft != nil || activeCandidate != nil else { return }
        draft = nil
        activeCandidate = nil
        perform { _ in try renderViewer() }
    }

    func reset() {
        guard var reset = recipe else { return }
        reset.globalOps = .identity
        reset.globalLUT = nil
        commit(reset, label: "Reset adjustments")
    }

    func showPixels(_ enabled: Bool) {
        fullResolution = enabled
        perform { _ in try renderViewer() }
    }

    func toggleBypass() {
        bypass.toggle()
        perform { _ in try renderViewer() }
    }

    func previewVersion(_ id: UUID) {
        perform {
            let saved = try $0.recipe(gradeID: id)
            activeCandidate = id
            try renderViewer(override: saved, savedGradeID: id)
        }
    }

    func applyVersion(_ id: UUID) {
        guard let project, let clip else { return }
        perform {
            _ = try $0.selectGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id, gradeID: id)
            try refreshProject()
            status = "Grade applied"
        }
    }

    func history(redo: Bool) {
        guard let project, let clip else { return }
        perform {
            if redo {
                _ = try $0.redoGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id)
            } else {
                _ = try $0.undoGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id)
            }
            try refreshProject()
        }
    }

    func approveWorking() {
        guard let project, let clip else { return }
        perform {
            _ = try $0.approveGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                    gradeID: clip.workingGradeID, scope: .shot)
            try refreshProject()
            status = "Grade approved for this shot"
        }
    }

    func lut(for recipe: RecipeV1) throws -> CubeLUT? {
        guard let value = recipe.globalLUT, let coordinator else { return nil }
        let manifest = try coordinator.artifact(digest: value.sha256)
        let keys = try CanonicalJSON.decode(JSONValue.self, from: manifest)
        guard let vertexDigest = keys["vertex_blob_sha256"]?.stringValue else {
            throw ContractError.invalid("The LUT manifest has no vertex artifact.")
        }
        return try CubeLUT.load(manifest: manifest, vertices: coordinator.artifact(digest: vertexDigest))
    }

    func importLUT() {
        guard let recipe else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        panel.message = "Only 3D LUTs with sRGB-encoded input and output are supported."
        panel.prompt = "Use as sRGB LUT"
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self, self.clip?.id == recipe.clipInstanceID else { return }
            var next = recipe
            perform {
                let cube = try CubeLUT.parse(Data(contentsOf: url), inputProfile: .sRGB, outputProfile: .sRGB)
                let vertices = try $0.putArtifact(cube.canonicalVertices, mediaType: "application/octet-stream", role: "lut_vertices")
                let manifest = try $0.putArtifact(cube.manifest, mediaType: "application/json", role: "lut", dependencies: [vertices])
                guard manifest == cube.digest else { throw ContractError.invalid("The LUT artifact identity changed.") }
                next.globalLUT = LUTReference(sha256: manifest, size: cube.size, strength: 1)
                commit(next, label: "Import 3D LUT")
            }
        }
    }

    func setLUTStrength(_ strength: Double) {
        guard var next = draft ?? recipe, next.globalLUT != nil else { return }
        next.globalLUT?.strength = strength
        cancelReferenceFit(for: next)
        draft = next
        perform { _ in try renderViewer() }
    }

    func removeLUT() {
        guard var recipe else { return }
        recipe.globalLUT = nil
        commit(recipe, label: "Remove LUT")
    }

    func renderViewer(override: RecipeV1? = nil, savedGradeID: UUID? = nil) throws {
        var comparisonRecipe: RecipeV1?
        if override == nil, draft == nil, let activeCandidate, let comparisonRequest,
           let candidate = comparisonRequest.candidates.first(where: { $0.row.gradeID == activeCandidate }) {
            if !fullResolution {
                showFrozenComparisonPreview(original: comparisonRequest.original,
                                            result: bypass ? comparisonRequest.original : candidate.image)
                return
            }
            comparisonRecipe = try coordinator?.recipe(gradeID: activeCandidate)
        }
        let regionCandidate = override == nil && draft == nil && activeCandidate == nil ? pendingStillRegionFit : nil
        let regionRecipe = try regionCandidate.flatMap { try coordinator?.recipe(gradeID: $0.gradeID) }
        guard let sample = fullResolution ? photo : preview,
              let chosen = override ?? draft ?? comparisonRecipe ?? regionRecipe ?? recipe else { return }
        guard let renderer else { throw ContractError.unsupported("The renderer could not start.") }
        let needOriginal = originalImage?.width != sample.width || originalImage?.height != sample.height
        let lookup = bypass ? nil : try lut(for: chosen)
        let isBypassed = bypass
        let selectedGrade = savedGradeID ?? regionCandidate?.gradeID ??
            (comparisonRecipe == nil ? clip?.workingGradeID : activeCandidate)
        let localPlan = isBypassed ? nil : try selectedGrade.flatMap { try stillPreviewPlan(for: chosen, gradeID: $0) }
        if synchronousVerification {
            let display = try PreviewRenderer.draw(sample, recipe: chosen, lut: lookup, renderer: renderer,
                                                  needOriginal: needOriginal, bypass: isBypassed, localPlan: localPlan)
            updatePreview(display, sample: sample)
            return
        }
        let generation = UUID()
        previewGeneration = generation
        previewTask?.cancel()
        previewTask = Task { [weak self, previewRenderer] in
            do {
                let display = try await previewRenderer.draw(sample, recipe: chosen, lut: lookup, renderer: renderer,
                                                             needOriginal: needOriginal, bypass: isBypassed, localPlan: localPlan)
                guard let self, self.previewGeneration == generation, !Task.isCancelled else { return }
                self.updatePreview(display, sample: sample)
            } catch {
                guard let self, self.previewGeneration == generation, !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }

    func showFrozenComparisonPreview(original: CGImage, result: CGImage) {
        previewTask?.cancel()
        previewGeneration = UUID()
        originalImage = original
        resultImage = result
        diagnosticCounts = "\(result.width) × \(result.height)"
    }

    private func updatePreview(_ display: PreviewRenderer.Result, sample: StillImage) {
        if let old = display.original { originalImage = old }
        resultImage = display.graded ?? originalImage
        diagnosticCounts = "\(sample.width) × \(sample.height)"
    }

    func refreshScope() throws -> WorkerScope {
        guard let project, let clip, let asset else { throw WorkerError.unavailable }
        return WorkerScope(projectID: project.id, revision: project.revision, sourceAssetID: asset.id,
                           sourceDigest: asset.sha256, clipInstanceID: clip.id, mappingID: clip.mappingID,
                           gradeID: clip.workingGradeID, themeID: project.themeID, themeVersionID: project.themeVersionID)
    }

    func assertCurrent(_ scope: WorkerScope) throws {
        guard project?.id == scope.projectID, project?.revision == scope.revision,
              clip?.id == scope.clipInstanceID, clip?.workingGradeID == scope.gradeID,
              project?.themeVersionID == scope.themeVersionID else {
            throw ContractError.invalid("A preview finished for an earlier edit.")
        }
    }

    func cancelAnalysis() {
        if let activeJob { _ = try? coordinator?.cancelJob(activeJob) }
        activeJob = nil
        currentOperation?.cancel()
        if currentOperation != nil { status = "Cancelled" }
        currentOperation = nil
        operationID = nil
    }

    private func cancelReferenceFit(for next: RecipeV1) {
        guard activeJob?.method == "reference.fit", next != (draft ?? recipe) else { return }
        cancelAnalysis()
        status = "Reference match cancelled while editing the grade."
    }

    func clearReferenceDisplay() {
        reference = nil
        referenceImage = nil
        selectedReferences = []
    }

    func clearApprovedExampleReplay() {
        approvedExampleImage = nil
        if viewerMode == .approvedExample { viewerMode = .result }
    }
}

private actor PreviewRenderer {
    struct Result: Sendable {
        let original: CGImage?
        let graded: CGImage?
    }

    func draw(
        _ image: StillImage, recipe: RecipeV1, lut: CubeLUT?, renderer: ColorRenderer,
        needOriginal: Bool, bypass: Bool, localPlan: StillGradeFramePlan?
    ) throws -> Result {
        try Self.draw(image, recipe: recipe, lut: lut, renderer: renderer, needOriginal: needOriginal,
                      bypass: bypass, localPlan: localPlan)
    }

    static func draw(
        _ image: StillImage, recipe: RecipeV1, lut: CubeLUT?, renderer: ColorRenderer,
        needOriginal: Bool, bypass: Bool, localPlan: StillGradeFramePlan?
    ) throws -> Result {
        try Task.checkCancellation()
        let original = needOriginal ? try StillMedia.displayImage(image.rgba, width: image.width, height: image.height) : nil
        if bypass { return Result(original: original, graded: nil) }
        let frame = try StillGradeFramePlan.render(image, recipe: recipe, lut: lut, renderer: renderer, plan: localPlan)
        try Task.checkCancellation()
        return try Result(original: original, graded: StillMedia.displayImage(frame.rgba, width: image.width, height: image.height))
    }
}
