import AppKit
import Foundation
import ImageIO
import Observation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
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
    /// Items still at the version they were added with, for the Overview's marks (N24).
    private(set) var ungradedClipIDs: Set<UUID> = []
    private(set) var mediaLibrary: [UUID: AssetRecord] = [:]
    var finalCutTimeline: ImportedFCPXMLTimeline?
    var finalCutAudioBundles: [UUID: URL] = [:]
    var versions: [GradeRecord] = []
    /// Match and comparison previews of this clip that were never kept. History groups them under Tried (N11).
    var triedVersionIDs: Set<UUID> = []
    /// Small pictures of saved versions for History. Versions never change, so each is drawn once.
    @ObservationIgnored var versionThumbnails: [UUID: CGImage] = [:]
    @ObservationIgnored var thumbnailSample: StillImage?
    /// Runs once the named photo's pixels are loaded, for a right-click action on a photo that wasn't open (N12).
    @ObservationIgnored var afterPhotoLoads: (clipID: UUID, action: @MainActor () -> Void)?
    /// The grade Copy Grade took, ready for Paste Grade (N12).
    var copiedGrade: CopiedGrade?
    /// The last photo export chosen in a save panel this session, for Export Again (N13).
    var lastStillExport: LastStillExport?
    /// Where export settings are read. Settings writes the standard defaults; a test can use its own (N13).
    @ObservationIgnored var exportPreferences: UserDefaults = .standard
    var project: ProjectRecord?
    var clip: ClipRecord?
    var asset: AssetRecord?
    var recipe: RecipeV1?
    private(set) var hasLocalContrast = false
    var draft: RecipeV1? { didSet { drafts?.changed() } }
    /// Mirrors unsaved drafts into the library journal once the workspace starts it.
    @ObservationIgnored var drafts: DraftRecovery?
    /// The open photo at screen size.
    var preview: StillImage?
    /// Every pixel of the open photo, held only while it is shown at 100% or more.
    private(set) var fullPixels: StillImage?
    private let previewRenderer = PreviewRenderer()
    private let neighbours = NeighbourPhotos()
    @ObservationIgnored private(set) var neighbourTask: Task<Void, Never>?
    private(set) var previewTask: Task<Void, Never>?
    private var previewGeneration = UUID()
    private let synchronousVerification: Bool
    private(set) var preparingStillPreview = false
    private var displayedGradeID: UUID?
    private(set) var protectionLabels: [UUID: String] = [:]
    /// Where each protected area sits on the photo, read from its saved mask, for the outlines in Protect.
    private(set) var protectionBoxes: [UUID: StillReferenceRectangle] = [:]
    var originalImage: CGImage?
    var resultImage: CGImage?
    var referenceImage: CGImage?
    var approvedExampleImage: CGImage?
    var reference: StillImage?
    var selectedReferences: [SelectedReferenceRecord] = []
    var primaryReference: SelectedReferenceRecord? { selectedReferences.first }
    var fullResolution = false
    var bypass = false
    /// The viewer shows what noise reduction takes away instead of the photo (N33).
    var showsRemovedNoise = false
    var comparisonPosition = 0.5
    var viewerMode: ViewerMode = .result
    var status = ""
    var linkingExternalOriginal = false
    /// What is in Recently Deleted, newest first (N23).
    private(set) var removedItems: [RemovedItem] = []
    /// The last thing that was removed, for Undo. Any other edit clears it.
    var recentRemoval: Removal?
    var isEmptying = false
    var findingOriginals = false
    /// Counts searches that found something, so the storage settings look again.
    var originalsFound = 0
    /// A backup takes the library's place the next time ThemeGrade opens.
    var restoreWaits = false
    var backupIssue: String?
    /// Reads the free space of a disk. A test can use its own.
    @ObservationIgnored var freeSpace: (URL) -> Int64? = DiskSpace.free
    private var activeRelinkTarget: RelinkTarget?
    var error: String?
    // Persistence admits one analysis job and one export concurrently.
    // The full ticket distinguishes attempts when a job is retried.
    struct RunningJob {
        let ticket: JobTicket
        let task: Task<Void, Never>
    }
    var analysis: RunningJob?
    var nativeExport: RunningJob?
    /// Several photos graded or exported in one action (N6). It runs one photo at a time.
    var photoBatch: PhotoBatch?
    var profileRequest: StillProfileRequest?
    var importing: Task<Void, Never>?
    /// Set while several photos are being imported.
    var importRun: ImportRun?
    /// Photos and videos dropped together, imported one after another (N26).
    var mixedImport: Task<Void, Never>?
    var isImporting: Bool { importing != nil || importRun != nil || mixedImport != nil }
    @ObservationIgnored var importGeneration = UUID()
    let mediaIntake = MediaIntake()
    var facets = Set(ReferenceInput.allFacets.compactMap(ReferenceFacet.init(rawValue:)))
    /// The reference strength. Balanced is the default for a new reference (N11).
    var strength = MatchIntensity.balanced.strength
    var comparisonRequest: StillComparisonRequest?
    /// The full-strength fit behind the open match preview, shown at `strength` (N11).
    var liveMatch: LiveMatch?
    /// The colour strength of the match preview, when it was moved apart from Light (N31).
    var colourStrength: Double?
    var moodTask: Task<Void, Never>?
    /// Saved styles, oldest first, and the one previewed on the open photo (N17).
    var styles: [StyleRecord] = []
    var liveStyle: LiveStyle?
    /// The whole look of a same-scene reference, previewed on the open photo at `strength` (N20).
    var liveLook: LiveLook?
    @ObservationIgnored var styleTask: Task<Void, Never>?
    @ObservationIgnored var lutTask: Task<Void, Never>?
    /// Counts prepared comparisons, so the viewer can switch to a comparison once for each new one (N10).
    var comparisonSerial = 0
    var comparisonSelection: ComparisonSelection?
    var comparisonTurn = ComparisonTurn()
    var comparisonPending = false
    var approvedOutcomes: [ApprovedOutcomeDetails] = []
    var relevantOutcomeIDs: [UUID]?
    var pendingRemember: RememberResult?
    var dismissedRememberIDs = Set<UUID>()
    var activeCandidate: UUID?
    @ObservationIgnored var stillPreviewGrade: (id: UUID, plan: FrozenLocalGrade)?
    var stillRegionMarks = StillRegionMarks()
    var stagedStillRegionFit: StillRegionFit?
    /// Draft boxes from Suggest areas. They are kept in memory only.
    var protectionSuggestions: ProtectionSuggestionSet?
    var protectionSuggestionNotice: String?
    var protectionSuggestionRun: ProtectionSuggestionRun?
    var clarityRun: ClarityRun?
    var clarityNotice: String?
    /// The area chosen in Adjust, or nil for the whole photo (N18). It is also the ID of the area's layer.
    var selectedAreaID: UUID?
    /// An added area with no adjustment yet. The photo looks the same, so nothing is saved.
    var pendingArea: PendingArea?
    /// A saved area while one of its handles or shape controls moves.
    var movingArea: MovingArea?
    /// Tints the chosen area on the photo.
    var showsAreaTint = true
    /// Saved areas by mask digest, read once each.
    @ObservationIgnored var savedAreas: [String: SavedPhotoArea] = [:]
    /// Whether a saved area and a protected one meet, by their two digests.
    @ObservationIgnored var protectionOverlaps: [String: Bool] = [:]
    /// What the app found in the open photo, so a second area is immediate.
    @ObservationIgnored var foundAreas: (sourceDigest: String, areas: FoundAreas)?
    var areaSearch: AreaSearch?
    var areaNotice: String?
    /// Finds the sky, subject and people. A test can use its own.
    @ObservationIgnored var findAreas: @Sendable (CGImage, MaskRasterSize) throws -> FoundAreas = AreaFinder.find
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

    init(root: URL?, persistenceFault: ((PersistenceCheckpoint) throws -> Void)?, synchronousVerification: Bool? = nil,
         acquireMetalRenderer: () throws -> ColorRenderer) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ThemeGrade", isDirectory: true)
        self.root = base
        self.synchronousVerification = synchronousVerification ?? (root != nil)
        renderer = (try? acquireMetalRenderer()) ?? (try? ColorRenderer(backend: .cpu))
        worker = WorkerClient(root: base.appendingPathComponent("AnalysisStaging", isDirectory: true), appBundle: .main)
        do {
            let restored = try Self.finishRestoring(base)
            coordinator = try ProjectCoordinator(root: base, faultInjector: persistenceFault)
            coordinator?.rebuildConversion = SourceLibrary.rebuildConversion
            if let restored { status = restored }
        }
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

    /// The adjustments of the chosen area, or of the whole photo.
    var visibleOps: OpsV1 {
        guard let shown = draft ?? recipe else { return .identity }
        guard let selectedAreaID else { return shown.globalOps }
        return shown.localLayers.first { $0.id == selectedAreaID }?.ops ?? .identity
    }
    var isBusy: Bool { analysis != nil || photoBatch?.isRunning == true }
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
            styles = try state.styles()
            removedItems = try state.removedItems()
        }
    }

    func refreshProject(choose clipID: UUID? = nil, prepared: StillImage? = nil) throws {
        guard let state = coordinator, let projectID = project?.id else { return }
        let previousPin = project?.themeVersionID
        project = try state.project(id: projectID)
        if project?.themeVersionID != previousPin { refreshExamples() }
        pendingRemember = try state.pendingRemember(projectID: projectID).first { !dismissedRememberIDs.contains($0.macroID) }
        clips = try state.clips(projectID: projectID)
        ungradedClipIDs = try state.ungradedClips(projectID: projectID)
        mediaLibrary = try state.assets(projectID: projectID)
        finalCutTimeline = try state.importedFCPXMLTimeline(projectID: projectID)
        let selected = clipID ?? clip?.id
        let firstTimelineClip = finalCutTimeline?.items.compactMap(\.clipInstanceID).first
        if let selection = clips.first(where: { $0.id == selected }) ??
            clips.first(where: { $0.id == firstTimelineClip }) ?? clips.first {
            try loadClip(selection, prepared: prepared)
        } else {
            clearClip()
        }
        refreshLibrary()
    }

    /// After one item's grade changed: reads that item again, not the whole project (N24-T05).
    func refreshGrade(of clipID: UUID) throws {
        guard let state = coordinator, let projectID = project?.id,
              let index = clips.firstIndex(where: { $0.id == clipID }) else { return try refreshProject() }
        let previousPin = project?.themeVersionID
        project = try state.project(id: projectID)
        if project?.themeVersionID != previousPin { refreshExamples() }
        pendingRemember = try state.pendingRemember(projectID: projectID).first { !dismissedRememberIDs.contains($0.macroID) }
        let item = try state.clip(id: clipID)
        clips[index] = item
        if clip?.id == clipID { try loadClip(item) }
        let history = clip?.id == clipID ? versions : try state.grades(clipID: clipID)
        if history.first(where: { $0.id == item.workingGradeID })?.parentID == nil {
            ungradedClipIDs.insert(clipID)
        } else {
            ungradedClipIDs.remove(clipID)
        }
        refreshLibrary()
    }

    /// Shows media that was just added, without touching the open photo or its unsaved changes.
    func refreshMedia() throws {
        guard let state = coordinator, let projectID = project?.id else { return }
        project = try state.project(id: projectID)
        clips = try state.clips(projectID: projectID)
        ungradedClipIDs = try state.ungradedClips(projectID: projectID)
        mediaLibrary = try state.assets(projectID: projectID)
        refreshLibrary()
    }

    private func clearStillPreview() {
        previewTask?.cancel()
        previewTask = nil
        previewGeneration = UUID()
        preparingStillPreview = false
        displayedGradeID = nil
        fullPixels = nil
        preview = nil
        originalImage = nil
        resultImage = nil
        diagnosticCounts = ""
    }

    func clearClip() {
        clearStillPreview()
        clip = nil
        asset = nil
        recipe = nil
        hasLocalContrast = false
        draft = nil
        settleAreas(photoChanged: true)
        versions = []
        triedVersionIDs = []
        versionThumbnails = [:]
        thumbnailSample = nil
        clearApprovedExampleReplay()
        activeCandidate = nil
        closeLookPreviews()
        resetComparison()
        retireStaleProtectionSuggestions()
        retireClarity()
    }

    func selectProject(_ id: UUID) {
        let stoppedImport = importing != nil && importRun == nil
        cancelImport()
        cancelAnalysis()
        perform {
            clearClip()
            clearReferenceDisplay()
            finalCutTimeline = nil
            project = try $0.project(id: id)
            refreshExamples()
            do {
                try refreshProject()
            } catch {
                // The project owns the saved reference even while its first clip needs relinking.
                try? restoreReference()
                throw error
            }
            try restoreReference()
            if stoppedImport { status = "Import stopped because another project was opened." }
        }
    }

    func selectClip(_ id: UUID) {
        stopAnalysis()
        guard let item = clips.first(where: { $0.id == id }) else { return }
        if clip?.id != item.id { relevantOutcomeIDs = nil }
        perform { _ in try loadClip(item) }
    }

    private func loadClip(_ item: ClipRecord, prepared: StillImage? = nil) throws {
        guard let coordinator else { return }
        let changed = item.id != clip?.id
        // ⌘Z takes back the last thing done, which is now this version and not a removal before it.
        if !changed, item.workingGradeID != clip?.workingGradeID { recentRemoval = nil }
        if changed {
            afterPhotoLoads = nil
            clearStillPreview()
            retireClarity()
            clearApprovedExampleReplay()
            viewerMode = .result
            stillPreviewGrade = nil
            stagedStillRegionFit = nil
        }
        clip = item
        draft = nil
        movingArea = nil
        activeCandidate = nil
        closeLookPreviews()
        versions = try coordinator.grades(clipID: item.id)
        triedVersionIDs = try coordinator.neverCurrentCandidates(clipID: item.id)
        hasLocalContrast = false
        recipe = try coordinator.recipe(gradeID: item.workingGradeID)
        // Read only the small manifest when loading a grade. The inspector
        // must not decode the LUT vertices on every playback frame.
        if let reference = recipe?.globalLUT {
            let manifest = try coordinator.artifact(digest: reference.sha256)
            hasLocalContrast = try CanonicalJSON.decode(JSONValue.self, from: manifest)["local_contrast"] != nil
        }
        protectionLabels = [:]
        for lock in recipe?.appearanceLocks ?? [] {
            protectionLabels[lock.id] = try? coordinator.regionLabel(clipID: item.id, lock: lock)
        }
        settleAreas(photoChanged: changed)
        let record = try coordinator.asset(id: item.sourceAssetID)
        asset = record
        protectionBoxes = record.mediaKind == .still
            ? Self.protectionBoxes(recipe?.appearanceLocks ?? [], clip: item, state: coordinator) : [:]
        retireStaleProtectionSuggestions()
        if let project, let comparisonRequest,
           comparisonRequest.binding != StillComparisonRequest.Binding(project: project, clip: item, sourceDigest: record.sha256) {
            resetComparison()
        }
        if record.mediaKind == .video {
            if !changed { clearStillPreview() }
            return
        }
        if let prepared, prepared.sourceDigest == record.sha256 {
            preview = prepared
        } else if preview?.sourceDigest != record.sha256 {
            if !changed { clearStillPreview() }
            let library = SourceLibrary(coordinator)
            if !synchronousVerification {
                loadStillPreview(record, clipID: item.id, library: library)
                return
            }
            preview = try library.readStillPreview(record)
        }
        try renderViewer()
    }

    private func loadStillPreview(_ record: AssetRecord, clipID: UUID, library: SourceLibrary) {
        let generation = previewGeneration
        preparingStillPreview = true
        previewTask = Task { [weak self, previewRenderer, neighbours] in
            do {
                let loaded: StillImage
                if let ready = await neighbours.photo(record) {
                    // The file may have changed or gone since it was read.
                    try await Task.detached(priority: .userInitiated) { try library.verifyOriginal(record) }.value
                    loaded = ready
                } else {
                    loaded = try await previewRenderer.load(record, library: library)
                }
                guard let self, !Task.isCancelled, self.previewGeneration == generation,
                      self.clip?.id == clipID, self.asset == record else { return }
                self.preview = loaded
                try self.renderViewer()
                if let pending = self.afterPhotoLoads, pending.clipID == clipID {
                    self.afterPhotoLoads = nil
                    pending.action()
                }
                self.prepareNeighbours()
            } catch {
                guard let self, !Task.isCancelled, self.previewGeneration == generation else { return }
                self.preparingStillPreview = false
                self.error = error.localizedDescription
            }
        }
    }

    private func prepareNeighbours() {
        guard let coordinator, let clip else { return }
        let photos = clips.filter { mediaLibrary[$0.sourceAssetID]?.mediaKind == .still }
        guard let index = photos.firstIndex(where: { $0.id == clip.id }) else { return }
        let assets = [index + 1, index - 1].filter(photos.indices.contains).compactMap { mediaLibrary[photos[$0].sourceAssetID] }
        let library = SourceLibrary(coordinator)
        neighbourTask?.cancel()
        neighbourTask = Task(priority: .utility) { [neighbours] in await neighbours.prepare(assets, library: library) }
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

    static let sampleProjectName = "Sample — match a look"

    /// Opens a sample project: a photo to grade and a reference with the look to match.
    func openSample() {
        guard let photo = Bundle.main.url(forResource: "sample-photo", withExtension: "jpg", subdirectory: "Sample"),
              let look = Bundle.main.url(forResource: "sample-reference", withExtension: "jpg", subdirectory: "Sample") else {
            guard let sample = Bundle.main.url(forResource: "tagged_srgb_2x2", withExtension: "png", subdirectory: "Fixtures") else {
                error = "The bundled sample is unavailable."
                return
            }
            startStillImport(sample)
            return
        }
        if let existing = projects.first(where: { $0.name == Self.sampleProjectName }) {
            selectProject(existing.id)
            if !clips.isEmpty { return }
        } else {
            createProject(Self.sampleProjectName)
        }
        // The sample lives inside the app, which every update replaces, so the library keeps its own copy.
        guard project?.name == Self.sampleProjectName, let task = startStillImport(photo, copyIntoLibrary: true) else { return }
        Task { [weak self] in
            await task.value
            guard let self, self.error == nil, self.project?.name == Self.sampleProjectName,
                  self.clip != nil, self.primaryReference == nil else { return }
            self.startStillImport(look, asReference: true, copyIntoLibrary: true)
        }
    }

    func relink(onCompletion: @escaping @MainActor () -> Void = {}) {
        guard !linkingExternalOriginal, let target = relinkTarget else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = target.mediaKind == .video ? [.movie] : StillMedia.importTypes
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
        let coordinator: ProjectCoordinator

        init(_ coordinator: ProjectCoordinator) { self.coordinator = coordinator }

        func artifact(digest: String) throws -> Data { try coordinator.artifact(digest: digest) }

        func prepare(_ input: StillAssetInput) throws -> PreparedStillImport {
            try coordinator.prepareStillImport(input)
        }

        func prepare(_ input: VideoAssetInput) throws -> PreparedVideoImport {
            try coordinator.prepareVideoImport(input)
        }

        /// The original's location, after checking it is still the imported file.
        func sourceURL(_ assetID: UUID) throws -> URL { try coordinator.sourceURL(assetID: assetID) }

        /// Finds the original and checks its full content hash without decoding it.
        func verifyOriginal(_ asset: AssetRecord) throws {
            _ = try coordinator.sourceURL(assetID: asset.id)
        }

        func readStill(_ asset: AssetRecord) throws -> StillImage {
            try Task.checkCancellation()
            return try readStill(asset, from: coordinator.stillSource(assetID: asset.id))
        }

        /// The checked original's bytes, for reading its pixels and its details from one read (N33).
        func stillFile(_ asset: AssetRecord) throws -> StillSource { try coordinator.stillSource(assetID: asset.id) }

        func readStill(_ asset: AssetRecord, from file: StillSource) throws -> StillImage {
            try Task.checkCancellation()
            let source = try convert(file) { try $0.image(named: asset.sha256) } ?? StillMedia.open(file.data, declareSRGB: true)
            guard source.sourceDigest == asset.sha256, source.width == asset.width, source.height == asset.height else {
                throw ContractError.invalid("The source file has changed.")
            }
            return source
        }

        /// The same colours at screen size, read straight from the file.
        func readStillPreview(_ asset: AssetRecord, maxEdge: Int = 1280, reduced: Bool = false) throws -> StillImage {
            try Task.checkCancellation()
            let file = try coordinator.stillSource(assetID: asset.id)
            try Task.checkCancellation()
            let preview = try convert(file) { try $0.preview(maxEdge: maxEdge, named: asset.sha256) }
                ?? StillMedia.openPreview(file.data, declareSRGB: true, maxEdge: maxEdge, reduced: reduced)
            guard preview.sourceDigest == asset.sha256, Self.sameShape(preview, asset) else {
                throw ContractError.invalid("The source file has changed.")
            }
            return preview
        }

        /// Whether a smaller picture keeps the photo's shape rather than turning it on its side. A nearly square photo
        /// such as 1,824 × 1,825 can come out exactly square when made smaller, so its shape is compared with the
        /// photo's and with the photo turned, and the closer one wins.
        nonisolated static func sameShape(_ preview: StillImage, _ asset: AssetRecord) -> Bool {
            let shape = log(Double(preview.width) / Double(preview.height)), photo = log(Double(asset.width) / Double(asset.height))
            return abs(shape - photo) <= abs(shape + photo)
        }

        /// Nil for a photo that can be read as it is. The converted pixels are compared with the ones at import.
        private func convert(_ file: StillSource, read: (ConvertedPhoto) throws -> StillImage) throws -> StillImage? {
            guard let expected = file.convertedPixels else { return nil }
            guard let photo = try StillMedia.convert(file.data, declareSRGB: true, fileExtension: file.fileExtension) else {
                throw ContractError.invalid("The source file has changed.")
            }
            var image = try read(photo)
            image.isConvertedDifferently = photo.pixelsSHA256 != expected
            return image
        }

        /// A small picture of a photo for the media list, read from the library's checked source.
        /// The source's own orientation is applied; nothing is written.
        func thumbnail(_ asset: AssetRecord, maxPixelSize: Int) throws -> CGImage? {
            guard asset.mediaKind == .still else { return nil }
            let url = try coordinator.sourceURL(assetID: asset.id)
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ] as CFDictionary)
        }

        func inspectVideo(assetID: UUID, expectedDigest: String) async throws -> VideoSource {
            let url = try coordinator.sourceURL(assetID: assetID)
            let saved = try coordinator.asset(id: assetID).savedColorFormat()
            return try await VideoMedia.inspect(url, expectedManagedDigest: expectedDigest).reading(as: saved)
        }

        func freezeLocalGrade(gradeID: UUID, sourceRange: RationalRange) throws -> FrozenLocalGrade {
            try coordinator.freezeLocalGrade(gradeID: gradeID, sourceRange: sourceRange)
        }

        func savedPreviewMaxEdge(digest: String) throws -> Int {
            let preview = try StillMedia.open(coordinator.artifact(digest: digest))
            return max(preview.width, preview.height)
        }

        fileprivate func relink(to url: URL, target: RelinkTarget) throws -> Result<StillImage?, Error> {
            _ = try coordinator.relinkAsset(projectID: target.projectID, expectedRevision: target.revision,
                                            assetID: target.assetID, url: url)
            guard target.mediaKind == .still else { return .success(nil) }
            return Result { try readStillPreview(coordinator.asset(id: target.assetID)) }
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
                        self.fullPixels = nil
                        self.preview = still
                    }
                    try self.refreshProject(choose: target.clipID)
                    self.status = "Source relinked"
                    onCompletion()
                } catch {
                    self.error = "Found the original file, but it couldn’t be opened again. Open it from the media list. \(error.localizedDescription)"
                }
            } catch {
                guard let self, self.relinkTarget == target, !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }

    /// Changes the adjustments of the chosen area, or of the whole photo. The change stays unsaved until `commitDraft`.
    func edit(_ update: (inout OpsV1) -> Void) {
        if selectedAreaID != nil {
            editArea { update(&$0.ops) }
        } else {
            change { update(&$0.globalOps) }
        }
    }

    func change(_ update: (inout RecipeV1) -> Void) {
        do {
            guard var next = try recipeForEditing() else { return }
            update(&next)
            try next.validated()
            cancelReferenceFit(for: next)
            draft = next
            if let pendingArea, next.localLayers.contains(where: { $0.id == pendingArea.id }) { self.pendingArea = nil }
            bypass = false
            activeCandidate = nil
            closeLookPreviews()
            if viewerMode == .original || viewerMode == .reference || viewerMode == .approvedExample { viewerMode = .result }
            try renderViewer()
        } catch { self.error = error.localizedDescription }
    }

    func commitDraft(label: String = "Manual adjustment") {
        guard let draft, let current = recipe else { return }
        // An area's change is named after the area, for example "Sky · Exposure".
        let label = selectedAreaID == nil ? label : areaVersionLabel(label)
        self.draft = nil
        if draft == current { return }
        commit(draft, label: label)
    }

    func commit(_ proposed: RecipeV1, label: String) {
        guard let project, let clip else { return }
        perform {
            _ = try $0.commitManualGrade(projectID: project.id, expectedRevision: project.revision,
                                         clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: proposed, label: label)
            try refreshGrade(of: clip.id)
            status = "Grade saved"
        }
    }

    func cancelDraft() {
        guard draft != nil || isPreviewing || pendingArea != nil || movingArea != nil else { return }
        draft = nil
        movingArea = nil
        if pendingArea != nil { pendingArea = nil; selectedAreaID = nil }
        activeCandidate = nil
        closeLookPreviews()
        perform { _ in try renderViewer() }
    }

    func reset() {
        if selectedAreaID != nil { resetArea(); return }
        guard var reset = recipe else { return }
        reset.globalOps = .identity
        reset.globalLUT = nil
        reset.detail = nil
        commit(reset, label: "Reset adjustments")
    }

    func showPixels(_ enabled: Bool) {
        fullResolution = enabled
        if !enabled { fullPixels = nil }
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
            closeLookPreviews()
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

    var canReviewStillGrade: Bool {
        guard let clip, let preview, preview.sourceDigest == asset?.sha256,
              displayedGradeID == clip.workingGradeID else { return false }
        return resultImage != nil && !preparingStillPreview && !bypass && draft == nil &&
            !isPreviewing && pendingStillRegionFit == nil
    }

    func approveWorking() {
        guard canReviewStillGrade, let project, let clip else { return }
        perform {
            _ = try $0.approveGrade(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                    gradeID: clip.workingGradeID, scope: .shot)
            try refreshProject()
            status = "Grade approved for this shot"
        }
    }

    func lut(for recipe: RecipeV1) throws -> CubeLUT? {
        guard let value = recipe.globalLUT, let coordinator else { return nil }
        // A previewed look isn't stored until it is kept.
        if let liveLook, liveLook.lut.sha256 == value.sha256 { return liveLook.cube }
        return try Self.cube(digest: value.sha256, in: coordinator)
    }

    func storeLUT(_ cube: CubeLUT, in state: ProjectCoordinator) throws {
        let vertices = try state.putArtifact(cube.canonicalVertices, mediaType: "application/octet-stream", role: "lut_vertices")
        let manifest = try state.putArtifact(cube.manifest, mediaType: "application/json", role: "lut", dependencies: [vertices])
        guard manifest == cube.digest else { throw ContractError.invalid("The LUT artifact identity changed.") }
    }

    func importLUT(video: VideoStudio? = nil) {
        guard let recipe else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        panel.message = recipe.inputProfileID == .sRGB
            ? "Choose a 3D LUT (.cube) made for normal sRGB pictures. Camera LUTs for Log footage don’t fit a photo."
            : "Choose a 3D LUT (.cube) made for normal Rec. 709 video. ThemeGrade turns Log footage into normal video itself, so camera LUTs for Log don’t fit."
        panel.prompt = "Apply LUT"
        panel.chooseWorkspaceURL { [weak self] url in
            guard let self, self.clip?.id == recipe.clipInstanceID, self.recipe == recipe else { return }
            applyLUTFile(url, video: video)
        }
    }

    /// Reads a .cube file for the open photo or video, in its own colours, and saves it as a new version.
    func applyLUTFile(_ url: URL, video: VideoStudio? = nil) {
        guard var next = recipe else { return }
        perform {
            let profile = next.inputProfileID
            let cube = try CubeLUT.parse(Data(contentsOf: url), inputProfile: profile, outputProfile: profile)
            try storeLUT(cube, in: $0)
            next.globalLUT = try cube.reference()
            video?.stop()
            commit(next, label: "Import 3D LUT")
            video?.synchronizeGrade()
        }
    }

    /// Saves the tone curve and split tone a video showed while they moved, for the whole clip (N26).
    func keepVideoShape(_ video: VideoStudio, label: String) {
        guard let shape = video.shapePreview else { return }
        video.shapePreview = nil
        guard let recipe else { return }
        let next = shape.applied(to: recipe)
        guard next != recipe else { video.seek(video.sample); return }
        video.stop()
        commit(next, label: label)
        video.synchronizeGrade()
    }

    /// Why a style can't be previewed on the open video now, or nil.
    func videoStyleBlocker(_ video: VideoStudio) -> String? {
        if video.clip == nil || recipe == nil || video.clip?.id != clip?.id { return "Open a video first." }
        if !video.canUseSource { return "Find the original video first." }
        if video.hasDraftControls { return "Save or discard the video's change first." }
        if video.operation != nil { return "Wait for the video's current task to finish." }
        return nil
    }

    /// Shows a style on the open video. Nothing is saved until Keep Style.
    func previewVideoStyle(_ style: StyleRecord, video: VideoStudio) {
        if let blocker = videoStyleBlocker(video) { error = blocker; return }
        perform { _ in
            let lut = try styleCube(style).reference()
            video.stylePreview = .init(style: style, lut: lut, strength: video.stylePreview?.strength ?? 1)
            video.seek(video.sample)
            status = "Previewing “\(style.name)” on this clip. Keep it or discard it under the styles."
        }
    }

    func setVideoStyleStrength(_ strength: Double, video: VideoStudio) {
        guard video.stylePreview != nil else { return }
        video.stylePreview?.strength = min(1, max(0, strength))
        video.seek(video.sample)
    }

    /// Saves the previewed style as the clip's LUT, at the strength shown, as a new version.
    func keepVideoStyle(_ video: VideoStudio) {
        guard let preview = video.stylePreview, var next = recipe else { return }
        video.stylePreview = nil
        guard preview.strength > 0 else { video.seek(video.sample); return }
        next.globalLUT = preview.lut
        next.globalLUT?.strength = preview.strength
        video.stop()
        commit(next, label: LiveStyle.label(preview.style.name, strength: preview.strength))
        video.synchronizeGrade()
        status = "Kept “\(preview.style.name)” on this clip."
    }

    func discardVideoStyle(_ video: VideoStudio) {
        guard video.stylePreview != nil else { return }
        video.stylePreview = nil
        video.seek(video.sample)
    }

    /// Saves the LUT strength a video slider showed while it moved (N26).
    func keepVideoLUTStrength(_ video: VideoStudio) {
        guard let strength = video.lutStrengthPreview else { return }
        video.lutStrengthPreview = nil
        guard var next = recipe, next.globalLUT != nil, next.globalLUT?.strength != strength else {
            video.seek(video.sample)
            return
        }
        next.globalLUT?.strength = strength
        video.stop()
        commit(next, label: "LUT Strength")
        video.synchronizeGrade()
    }

    func setLUTStrength(_ strength: Double) {
        guard var next = draft ?? recipe, next.globalLUT != nil else { return }
        next.globalLUT?.strength = strength
        cancelReferenceFit(for: next)
        draft = next
        closeLookPreviews()
        perform { _ in try renderViewer() }
    }

    func removeLUT(video: VideoStudio? = nil) {
        guard var recipe else { return }
        recipe.globalLUT = nil
        video?.stop()
        commit(recipe, label: "Remove LUT")
        video?.synchronizeGrade()
    }

    func canRemoveLocalContrast(video: VideoStudio? = nil) -> Bool {
        guard hasLocalContrast, !isBusy, draft == nil, !isPreviewing,
              pendingStillRegionFit == nil, let clip, let recipe, recipe.clipInstanceID == clip.id else { return false }
        guard let video else { return asset?.mediaKind == .still }
        return video.studio === self && video.canUseSource && video.operation == nil && !video.hasDraftControls
            && video.clip?.workingGradeID == clip.workingGradeID && video.recipe == recipe
    }

    func removeLocalContrast(video: VideoStudio? = nil) {
        guard canRemoveLocalContrast(video: video), var next = recipe, let reference = next.globalLUT else { return }
        perform { state in
            guard let current = try lut(for: next), current.localContrast != nil else { return }
            let colourOnly = try current.withLocalContrast(nil)
            next.globalLUT = try colourOnly.reference(strength: reference.strength)
            try storeLUT(colourOnly, in: state)
            video?.stop()
            commit(next, label: Self.removedLocalContrast)
            video?.synchronizeGrade()
        }
    }

    func renderViewer(override: RecipeV1? = nil, savedGradeID: UUID? = nil) throws {
        displayedGradeID = nil
        var comparisonRecipe: RecipeV1?
        if override == nil, draft == nil, let liveMatch, let activeCandidate, activeCandidate == liveMatchGradeID {
            // A match preview follows the strength slider, rendered like any saved grade.
            comparisonRecipe = liveMatch.recipe(at: strength, colour: colourStrength)
        } else if override == nil, draft == nil, let activeCandidate, let comparisonRequest,
           let candidate = comparisonRequest.candidates.first(where: { $0.row.gradeID == activeCandidate }) {
            if !fullResolution {
                showFrozenComparisonPreview(original: comparisonRequest.original,
                                            result: bypass ? comparisonRequest.original : candidate.image)
                return
            }
            comparisonRecipe = try coordinator?.recipe(gradeID: activeCandidate)
        } else if override == nil, draft == nil, let activeCandidate,
                  versions.contains(where: { $0.id == activeCandidate }) {
            comparisonRecipe = try coordinator?.recipe(gradeID: activeCandidate)
        }
        let regionCandidate = override == nil && draft == nil && activeCandidate == nil ? pendingStillRegionFit : nil
        let regionRecipe = try regionCandidate.flatMap { try coordinator?.recipe(gradeID: $0.gradeID) }
        if fullResolution, fullPixels == nil, preview != nil {
            return try loadFullPixels { try self.renderViewer(override: override, savedGradeID: savedGradeID) }
        }
        guard let sample = fullResolution ? fullPixels : preview,
              let chosen = override ?? draft ?? comparisonRecipe ?? regionRecipe ?? liveStyle?.recipe ?? liveLook?.recipe ?? recipe else { return }
        guard let renderer else { throw ContractError.unsupported("The renderer could not start.") }
        let needOriginal = originalImage?.width != sample.width || originalImage?.height != sample.height
        let lookup = bypass ? nil : try lut(for: chosen)
        let isBypassed = bypass
        let selectedGrade = savedGradeID ?? regionCandidate?.gradeID ??
            (comparisonRecipe == nil ? clip?.workingGradeID : activeCandidate)
        let liveLayers = isBypassed || override != nil ? nil : try liveAreaLayers(for: chosen)
        let reviewID = !isBypassed && chosen == recipe && liveLayers == nil ? selectedGrade : nil
        // Live layers replace the saved ones, so the plan is the saved grade's and only its protection is used.
        var planned = chosen
        if liveLayers != nil, let recipe { planned.localLayers = recipe.localLayers }
        let localPlan = isBypassed ? nil : try selectedGrade.flatMap { try stillPreviewPlan(for: planned, gradeID: $0) }
        let removedNoise = showsRemovedNoise && !isBypassed ? chosen.finish?.noise : nil
        if synchronousVerification {
            let display = try PreviewRenderer.draw(sample, recipe: chosen, lut: lookup, renderer: renderer, needOriginal: needOriginal,
                                                   bypass: isBypassed, localPlan: localPlan, liveLayers: liveLayers,
                                                   removedNoise: removedNoise)
            updatePreview(display, sample: sample)
            displayedGradeID = reviewID
            return
        }
        let generation = UUID()
        previewGeneration = generation
        previewTask?.cancel()
        preparingStillPreview = true
        previewTask = Task { [weak self, previewRenderer] in
            do {
                let display = try await previewRenderer.draw(sample, recipe: chosen, lut: lookup, renderer: renderer,
                                                             needOriginal: needOriginal, bypass: isBypassed, localPlan: localPlan,
                                                             liveLayers: liveLayers, removedNoise: removedNoise)
                guard let self, self.previewGeneration == generation, !Task.isCancelled else { return }
                self.updatePreview(display, sample: sample)
                self.displayedGradeID = reviewID
                self.preparingStillPreview = false
            } catch {
                guard let self, self.previewGeneration == generation, !Task.isCancelled else { return }
                self.resultImage = nil
                self.preparingStillPreview = false
                self.error = error.localizedDescription
            }
        }
    }

    /// Reads every pixel for 100%. The screen-size picture stays on screen until they are ready.
    private func loadFullPixels(then show: @escaping () throws -> Void) throws {
        guard let coordinator, let asset else { return }
        let library = SourceLibrary(coordinator)
        if synchronousVerification {
            fullPixels = try library.readStill(asset)
            return try show()
        }
        let generation = UUID()
        previewGeneration = generation
        previewTask?.cancel()
        preparingStillPreview = true
        previewTask = Task { [weak self] in
            let read = Task.detached(priority: .userInitiated) { try library.readStill(asset) }
            do {
                let full = try await withTaskCancellationHandler { try await read.value } onCancel: { read.cancel() }
                guard let self, self.previewGeneration == generation, !Task.isCancelled else { return }
                self.fullPixels = full
                try show()
                await self.previewTask?.value
            } catch {
                guard let self, self.previewGeneration == generation, !Task.isCancelled else { return }
                self.preparingStillPreview = false
                self.error = error.localizedDescription
            }
        }
    }

    func showFrozenComparisonPreview(original: CGImage, result: CGImage) {
        displayedGradeID = nil
        previewTask?.cancel()
        previewGeneration = UUID()
        preparingStillPreview = false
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

    /// The status bar's Cancel: a running batch stops after the item in progress, otherwise the analysis stops.
    func cancelAnalysis() {
        // A running photo batch also counts as busy; its Cancel stops after the current photo.
        if let photoBatch, photoBatch.isRunning { photoBatch.cancel(); return }
        stopAnalysis()
    }

    /// Stops a match or other analysis of the open photo. A batch goes on: opening or editing a photo doesn't stop it (N26).
    func stopAnalysis() {
        guard let analysis else { return }
        _ = try? coordinator?.cancelJob(analysis.ticket)
        analysis.task.cancel()
        self.analysis = nil
        status = "Analysis cancelled"
    }

    func cancelExport() {
        guard let nativeExport else { return }
        _ = try? coordinator?.cancelJob(nativeExport.ticket)
        nativeExport.task.cancel()
        // Keep the ticket until staging cleanup and the terminal state are recorded.
    }

    private func cancelReferenceFit(for next: RecipeV1) {
        guard analysis?.ticket.method == "reference.fit", next != (draft ?? recipe) else { return }
        stopAnalysis()
        status = "Reference match cancelled while editing the grade."
    }

    func clearReferenceDisplay() {
        reference = nil
        referenceImage = nil
        selectedReferences = []
        strength = MatchIntensity.balanced.strength
    }

    func clearApprovedExampleReplay() {
        approvedExampleImage = nil
        if viewerMode == .approvedExample { viewerMode = .result }
    }
}

/// The photos on either side of the open one, read before anyone asks, so the next photo opens at once.
private actor NeighbourPhotos {
    private var ready: [StillImage] = []

    func photo(_ asset: AssetRecord) -> StillImage? { ready.first { $0.sourceDigest == asset.sha256 } }

    func prepare(_ neighbours: [AssetRecord], library: Studio.SourceLibrary) async {
        ready.removeAll { image in !neighbours.contains { $0.sha256 == image.sourceDigest } }
        for asset in neighbours where !Task.isCancelled && photo(asset) == nil {
            if let image = try? library.readStillPreview(asset) { ready.append(image) }
            // Someone may be waiting for the photo that was just read.
            await Task.yield()
        }
    }
}

private actor PreviewRenderer {
    // Serialise decode, resize and display work. Stale selections skip the next expensive step.
    func load(_ asset: AssetRecord, library: Studio.SourceLibrary) throws -> StillImage {
        try library.readStillPreview(asset)
    }

    struct Result: Sendable {
        let original: CGImage?
        let graded: CGImage?
    }

    func draw(
        _ image: StillImage, recipe: RecipeV1, lut: CubeLUT?, renderer: ColorRenderer,
        needOriginal: Bool, bypass: Bool, localPlan: StillGradeFramePlan?, liveLayers: [ResolvedLocalColorLayer]?,
        removedNoise: Double? = nil
    ) throws -> Result {
        try Self.draw(image, recipe: recipe, lut: lut, renderer: renderer, needOriginal: needOriginal,
                      bypass: bypass, localPlan: localPlan, liveLayers: liveLayers, removedNoise: removedNoise)
    }

    static func draw(
        _ image: StillImage, recipe: RecipeV1, lut: CubeLUT?, renderer: ColorRenderer,
        needOriginal: Bool, bypass: Bool, localPlan: StillGradeFramePlan?, liveLayers: [ResolvedLocalColorLayer]?,
        removedNoise: Double? = nil
    ) throws -> Result {
        try Task.checkCancellation()
        let original = needOriginal ? try StillMedia.displayImage(image.rgba, width: image.width, height: image.height) : nil
        if bypass { return Result(original: original, graded: nil) }
        if let strength = removedNoise, strength > 0 {
            // Grey where nothing changed; faces or fabric showing here means it is too strong (N33).
            let after = PhotoFinish.reduceNoise(image.rgba, width: image.width, height: image.height, strength: strength)
            return try Result(original: original, graded: StillMedia.displayImage(PhotoFinish.removed(before: image.rgba, after: after),
                                                                                  width: image.width, height: image.height))
        }
        let frame = try StillGradeFramePlan.render(image, recipe: recipe, lut: lut, renderer: renderer, plan: localPlan,
                                                   liveLayers: liveLayers)
        try Task.checkCancellation()
        return try Result(original: original, graded: StillMedia.displayImage(frame.rgba, width: image.width, height: image.height))
    }
}
