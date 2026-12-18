import AppKit
import AVFoundation
import Foundation
import Observation
import os
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

extension RecipeV1 {
    var hasSpatialEdits: Bool { !localLayers.isEmpty || !appearanceLocks.isEmpty }
}

@MainActor
@Observable
final class VideoStudio {
    let studio: Studio
    var source: VideoSource? {
        didSet { timecodeRate = source.map { VideoTimecode.nominalRate($0.frameIndex) } }
    }
    /// The whole-number rate the time label counts in, worked out once per source.
    @ObservationIgnored private(set) var timecodeRate: Int?
    private(set) var sourceFrameIndexDigest: String?
    var clip: ClipRecord?
    var recipe: RecipeV1?
    @ObservationIgnored private var localPreview: (gradeID: UUID, plan: FrozenLocalGrade)?

    var sample = 0
    /// LUT strength shown while its slider moves; saved when the slider is let go (N26).
    var lutStrengthPreview: Double?
    /// The tone curve and split tone of a whole clip, as shown while their controls move (N26).
    struct ClipShape: Equatable, Sendable {
        var curve = OpsV1.identity.curve
        var shadowRGB = OpsV1.identity.shadowRGB
        var highlightRGB = OpsV1.identity.highlightRGB

        /// The recipe with this curve and split tone everywhere, so changes over time keep their own light.
        func applied(to recipe: RecipeV1) -> RecipeV1 {
            func shaped(_ ops: OpsV1) -> OpsV1 {
                var ops = ops
                ops.curve = curve
                ops.shadowRGB = shadowRGB
                ops.highlightRGB = highlightRGB
                return ops
            }
            var next = recipe
            next.globalOps = shaped(recipe.globalOps)
            next.globalKeyframes = recipe.globalKeyframes.map {
                GradeKeyframe(sourceTime: $0.sourceTime, ops: shaped($0.ops), interpolation: $0.interpolation)
            }
            return next
        }
    }
    var shapePreview: ClipShape?
    /// The tone curve and split tone of the frame shown.
    private(set) var shape = ClipShape()
    /// A style shown on the clip until Keep Style or Discard (N26). On video it is used as it was learned.
    struct StylePreview: Equatable, Sendable {
        let style: StyleRecord
        let lut: LUTReference
        var strength = 1.0
    }
    var stylePreview: StylePreview?

    /// Ends every preview that hasn't been saved: a LUT strength, a curve or split tone, a style.
    func clearLookPreviews() {
        lutStrengthPreview = nil
        shapePreview = nil
        stylePreview = nil
    }

    /// The saved grade with what the controls show while they move or before Keep.
    func previewed(_ recipe: RecipeV1) -> RecipeV1 {
        var shown = recipe
        if let stylePreview {
            shown.globalLUT = stylePreview.lut
            shown.globalLUT?.strength = stylePreview.strength
        } else if let lutStrengthPreview, shown.globalLUT != nil {
            shown.globalLUT?.strength = lutStrengthPreview
        }
        return shapePreview?.applied(to: shown) ?? shown
    }
    var image: CGImage?
    var sourcePreview: StillImage?
    var sourceFrameImage: CGImage?
    var issue: String?
    private var unavailableSourceClipIDs: Set<UUID> = []
    var status = ""
    var diagnostics = ""
    var playing = false
    var previewMode = PreviewMode.result
    var comparisonPosition = 0.5
    private(set) var inspectSourcePixels = false
    private(set) var displayedSourcePixels = false
    var playTask: Task<Void, Never>?
    var frameTask: Task<Void, Never>?
    var operation: Task<Void, Never>?
    var cuts: Set<Int> = []
    var shotMapDigest: String?
    var exposure = 0.0
    var saturation = 1.0
    var warmth = 0.0
    var tint = 0.0
    var contrast = 1.0
    var controlDrafts: [UUID: VideoControlDraft] = [:] { didSet { studio.drafts?.changed() } }
    /// A restored mask drawing waits here until the mask editor opens its frame.
    var pendingMaskDrawing: PendingMaskDrawing? { didSet { studio.drafts?.changed() } }
    var drawingMask = false
    var preserveAudio = true
    var reviewCFR = false
    /// The clip on screen looks like flat camera footage and its file doesn't say which kind (N28).
    var looksUngraded = false
    @ObservationIgnored var footageCheck: Task<Void, Never>?
    var scope = VideoEditScope.shot
    var rangeStart = 0
    var rangeStartWasSet = false
    var rangeEnd: Int?
    var operationJob: JobTicket?
    var focusGeneration = UUID()
    var preparingPreview = false
    private var displayedSample: Int?
    private var displayedGeneration: UUID?
    private var operationGeneration: UUID?
    private(set) var operationStake = OperationStake.nothing
    @ObservationIgnored private var selectionLoad: (generation: UUID, task: Task<Void, Never>)?
    private var playGeneration: UUID?
    private var pendingPreview: PreviewRequest?
    private let viewportDecoder = VideoViewportDecoder()
    @ObservationIgnored private let previewMemoryPressure: any DispatchSourceMemoryPressure
    private(set) var reducesPreviewForMemoryPressure = false
    private(set) var previewCacheBufferBytes = 0
    @ObservationIgnored var observePreview: ((UUID, Int, PreviewRenderTiming, ContinuousClock.Instant) -> Void)?
    @ObservationIgnored var observePreviewDecoded: (@MainActor @Sendable () -> Void)?
    @ObservationIgnored var observePlayback: ((Int, ContinuousClock.Instant) -> Void)?

    enum VideoEditScope: String, CaseIterable, Sendable { case shot = "This Shot", project = "This Clip" }
    enum PreviewMode: String, CaseIterable {
        case original = "Original", split = "Split", result = "Result"
    }

    init(studio: Studio) {
        self.studio = studio
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        previewMemoryPressure = pressure
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let event = self.previewMemoryPressure.data
                self.updatePreviewMemoryPressure(!event.intersection([.warning, .critical]).isEmpty)
            }
        }
        pressure.activate()
    }

    func updatePreviewMemoryPressure(_ isUnderPressure: Bool) {
        guard isUnderPressure != reducesPreviewForMemoryPressure else { return }
        reducesPreviewForMemoryPressure = isUnderPressure
        clearPreviewCache()
        if isUnderPressure {
            inspectSourcePixels = false
            if let job = operationJob, job.method == "analysis.shots" {
                _ = try? studio.coordinator?.cancelJob(job)
                operation?.cancel()
                status = "Shot detection stopped due to memory pressure."
            }
        } else if canUseSource, !looksUngraded {
            // The check is skipped while memory is short, so a clip opened then still needs it.
            checkForUngradedFootage()
        }
        if canUseSource, !playing {
            seek(sample)
        }
    }

    var previewMaxEdge: Int { reducesPreviewForMemoryPressure ? 640 : 1280 }

    func clearPreviewCache() {
        viewportDecoder.clearPreviewCache()
        localPreview = nil
        previewCacheBufferBytes = 0
    }

    var project: ProjectRecord? { studio.project }
    var previewing: CGImage? { previewMode == .original ? sourceFrameImage : image }
    var previewComparison: StillPreview.Comparison? {
        guard previewMode == .split, let original = sourceFrameImage, let result = image,
              original.width == result.width, original.height == result.height else { return nil }
        return StillPreview.Comparison(original: original, fraction: comparisonPosition)
    }
    var showingPreviousPreview: Bool {
        previewing != nil && (preparingPreview || !canUseSource || displayedSample != sample
                              || displayedGeneration != focusGeneration)
    }
    var sourceNeedsRelink: Bool {
        guard let clipID = studio.clip?.id else { return false }
        return unavailableSourceClipIDs.contains(clipID)
    }
    var canUseSource: Bool { selectionMatches && source != nil && !sourceNeedsRelink }
    var canLocateOriginal: Bool {
        studio.asset?.mediaKind == .video && operation == nil && !preparingPreview
            && (sourceNeedsRelink || previewing == nil)
    }
    var canExportVideo: Bool { canUseSource && operation == nil && studio.nativeExport == nil && !hasDraftControls }
    var frameCount: Int { source?.frameIndex.samples.count ?? 0 }
    var selectionMatches: Bool {
        guard let clip else { return false }
        return studio.clip?.id == clip.id && studio.project?.id == clip.projectID
    }
    var currentTimeLabel: String {
        guard let source else { return "—" }
        return VideoTimecode.label(at: sample, in: source.frameIndex, rate: timecodeRate) ?? "—"
    }

    /// Chooses one or more videos, and photos with them if wanted, to grade in this project (N26).
    func pick() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie] + StillMedia.importTypes
        picker.allowsMultipleSelection = true
        picker.message = "Choose videos to grade, and photos with them if you like. They share this project's reference."
        picker.chooseWorkspaceURLs { [weak self] urls in
            guard let self else { return }
            if urls.count == 1 { self.open(urls[0]) } else { self.studio.openFiles(urls, video: self) }
        }
    }

    func open(_ url: URL, expectedDigest: String? = nil, development: Data? = nil) {
        guard let coordinator = studio.coordinator else { return }
        let library = Studio.SourceLibrary(coordinator)
        let selectedProject = studio.project
        let selectedClip = studio.clip?.id
        stop()
        launchOperation(status: "Importing \(url.lastPathComponent)…", keepsRunning: .importing(project: selectedProject?.id)) { scoped, id in
            let work = Task.detached(priority: .userInitiated) {
                let imported = try await NativeCapabilities.inspectVideoForImport(url)
                try Task.checkCancellation()
                guard expectedDigest.map({ $0 == imported.sha256 }) ?? true else {
                    throw VideoMediaError.read("The prepared movie changed. Develop it again.")
                }
                let range = imported.frameIndex.coverage
                let index = try CanonicalJSON.encode(imported.frameIndex)
                var input = try VideoAssetInput(url: url, width: imported.orientedWidth, height: imported.orientedHeight,
                    sourceStart: RationalTime(range.start), sourceEnd: RationalTime(range.end),
                    frameIndex: index, codec: imported.codec, bitDepth: imported.bitDepth,
                    orientation: imported.orientation, expectedSourceDigest: imported.sha256, expectedByteLength: imported.byteLength)
                input.development = development
                input.colorFormat = imported.colorFormat.rawValue
                try Task.checkCancellation()
                return (imported, try library.prepare(input))
            }
            let (imported, prepared) = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try scoped.checkOperation(id)
            guard scoped.studio.project?.id == selectedProject?.id else {
                throw VideoMediaError.read("Another project was opened. Choose the video again.")
            }
            // Opening something else in the meantime is fine. The video then arrives in the media list.
            let stays = scoped.studio.clip?.id != selectedClip
            if selectedProject == nil {
                scoped.studio.createProject(url.deletingPathExtension().lastPathComponent)
            }
            guard let project = scoped.studio.project else { return }
            let input = prepared.asset
            let identity = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
            _ = try coordinator.importVideo(projectID: project.id, expectedRevision: project.revision, prepared: prepared, recipe: identity)
            guard !stays else {
                try scoped.studio.refreshMedia()
                scoped.studio.status = "Imported \(url.lastPathComponent)"
                scoped.status = scoped.source.map(scoped.openedStatus) ?? ""
                return
            }
            scoped.operationStake = .nothing
            try scoped.studio.refreshProject(choose: input.clipID)
            try scoped.activate(imported, frameIndexDigest: prepared.frameIndexDigest)
        }
    }

    func synchronizeSelection() {
        guard studio.clip?.id != clip?.id else { return }
        clearLookPreviews()
        reopenSelected()
    }

    /// The read of a selection made while a frozen export holds the operation.
    var selectionLoading: Task<Void, Never>? { selectionLoad?.task }

    func synchronizeGrade() {
        guard selectionMatches, let current = studio.clip, let recipe = studio.recipe,
              clip?.workingGradeID != current.workingGradeID else { return }
        clearLookPreviews()
        clip = current
        self.recipe = recipe
        seek(sample)
    }

    func close() {
        stop()
        clearLookPreviews()
        invalidatePreview()
        selectionLoad?.task.cancel()
        selectionLoad = nil
        footageCheck?.cancel()
        cancel()
    }

    func reopenSelected() {
        stop()
        invalidatePreview()
        selectionLoad?.task.cancel()
        selectionLoad = nil
        // A frozen export owns its source, recipe and output, and an import owns its file. The new selection opens
        // beside them.
        let besideExport = operationJob?.method == "export" || isImportingIntoOpenProject
        guard let item = studio.clip, let asset = studio.asset, asset.mediaKind == .video,
              let coordinator = studio.coordinator else {
            if !besideExport { cancel() }
            source = nil
            unavailableSourceClipIDs.removeAll()
            sourceFrameIndexDigest = nil
            clip = nil
            recipe = nil
            image = nil
            sourceFrameImage = nil
            sourcePreview = nil
            inspectSourcePixels = false
            displayedSourcePixels = false
            displayedSample = nil
            cuts = []
            shotMapDigest = nil
            sample = 0
            diagnostics = ""
            if !besideExport { status = "" }
            return
        }
        let library = Studio.SourceLibrary(coordinator)
        let load: @MainActor (VideoStudio, () throws -> Void) async throws -> Void = { scoped, checkCurrent in
            let inspected: VideoSource
            let indexDigest: String
            do {
                let work = Task.detached {
                    try await library.inspectVideo(assetID: item.sourceAssetID, expectedDigest: asset.sha256)
                }
                inspected = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                indexDigest = ContentDigest.sha256(try CanonicalJSON.encode(inspected.frameIndex))
                guard inspected.sha256 == asset.sha256, indexDigest == asset.frameIndexDigest else {
                    throw VideoMediaError.read("The saved source or exact frame index cannot be verified.")
                }
            } catch {
                try checkCurrent()
                guard scoped.studio.clip?.id == item.id else { throw CancellationError() }
                scoped.markSourceUnavailable(clipID: item.id)
                throw error
            }
            try checkCurrent()
            guard scoped.studio.clip?.id == item.id else { throw CancellationError() }
            try scoped.activate(inspected, frameIndexDigest: indexDigest)
        }
        guard besideExport else {
            launchOperation(status: "Reading saved video…", keepsRunning: .nothing) { scoped, id in
                try await load(scoped) { try scoped.checkOperation(id) }
            }
            return
        }
        let generation = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            defer { if self.selectionLoad?.generation == generation { self.selectionLoad = nil } }
            do {
                try await load(self) {
                    try Task.checkCancellation()
                    guard self.selectionLoad?.generation == generation else { throw CancellationError() }
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError),
                      self.selectionLoad?.generation == generation else { return }
                self.issue = error.localizedDescription
            }
        }
        selectionLoad = (generation, task)
    }

    private func activate(_ inspected: VideoSource, frameIndexDigest: String) throws {
        let recovering = sourceNeedsRelink && selectionMatches
        if clip?.id != studio.clip?.id { displayedSample = nil }
        if inspected.sha256 != source?.sha256 || inspected.colorFormat != source?.colorFormat {
            image = nil
            sourceFrameImage = nil
            sourcePreview = nil
            inspectSourcePixels = false
            displayedSourcePixels = false
            diagnostics = ""
        }
        sourceFrameIndexDigest = frameIndexDigest
        source = inspected
        clip = studio.clip
        recipe = studio.recipe
        if let project, let clip, let saved = try studio.coordinator?.currentShotMap(projectID: project.id, clipID: clip.id) {
            cuts = Set(saved.cutSamples)
            shotMapDigest = saved.digest
        } else {
            cuts = []
            shotMapDigest = nil
        }
        unavailableSourceClipIDs.removeAll()
        if let draft = activeDraft {
            rangeStart = draft.rangeStart
            rangeStartWasSet = draft.rangeStartWasSet
            rangeEnd = draft.rangeEnd
            scope = draft.scope
        } else if !recovering {
            scope = .shot
            rangeStart = 0
            rangeStartWasSet = false
            rangeEnd = nil
        }
        if operationJob?.method != "export", !isImportingIntoOpenProject {
            status = openedStatus(inspected)
        }
        checkForUngradedFootage()
        let drawing = pendingMaskDrawing.flatMap { pending -> Int? in
            pending.frame.clipID == clip?.id && pending.frame.frameIndexDigest == frameIndexDigest ? pending.frame.sampleIndex : nil
        }
        seek(recovering ? sample : (activeDraft?.anchor ?? drawing ?? 0))
    }

    func seek(_ target: Int) {
        guard selectionMatches, let source, source.frameIndex.samples.indices.contains(target) else { return }
        let frame = source.frameIndex.samples[target]
        guard canUseSource else {
            // Refreshing saved controls at the current frame only needs the saved index and recipe.
            if target == sample, let recipe { updateControls(frame, recipe: previewed(recipe)) }
            return
        }
        guard let sourceFrameIndexDigest, let saved = recipe, let renderer = studio.renderer else { return }
        let recipe = previewed(saved)
        let previousPlayback = playTask
        stop()
        let generation = UUID()
        focusGeneration = generation
        sample = target
        let draft = updateControls(frame, recipe: recipe)
        do {
            pendingPreview = try PreviewRequest(generation: generation,
                cacheGeneration: viewportDecoder.cacheGeneration, source: source,
                frameIndexDigest: sourceFrameIndexDigest, frame: frame,
                recipe: draft, renderer: renderer, lut: studio.lut(for: recipe),
                localGrade: previewLocalGrade(for: recipe), sourcePixels: inspectSourcePixels,
                maxEdge: previewMaxEdge, allowsLockedInputCache: !reducesPreviewForMemoryPressure,
                measure: observePreview != nil, observeDecoded: observePreviewDecoded)
            preparingPreview = true
            drainPreviews(after: previousPlayback)
        } catch {
            pendingPreview = nil
            preparingPreview = false
            issue = error.localizedDescription
        }
    }

    func previewDraft(exposure: Double? = nil, saturation: Double? = nil, warmth: Double? = nil,
                      tint: Double? = nil, contrast: Double? = nil) {
        guard selectionMatches, let source, let recipe, source.frameIndex.samples.indices.contains(sample) else { return }
        guard var draft = activeDraft ?? initialControlDraft(), draft.frames.contains(sample) else { return }
        let saved = recipe.resolved(at: source.frameIndex.samples[sample].pts).globalOps
        if let exposure { draft.exposureTrim = exposure - saved.exposureEV }
        if let saturation { draft.saturationTrim = saturation - saved.saturation }
        if let warmth { draft.warmthTrim = warmth - saved.warmth }
        if let tint { draft.tintTrim = tint - saved.tint }
        if let contrast { draft.contrastTrim = contrast - saved.contrast }
        controlDrafts[draft.clipID] = draft.isUnchanged ? nil : draft
        seek(sample)
        if hasDraftControls, let job = operationJob, job.method == "reference.fit" {
            _ = try? studio.coordinator?.cancelJob(job)
            operation?.cancel()
            status = "Reference match cancelled after a manual adjustment"
        }
    }

    func setSourceInspection(_ enabled: Bool) {
        guard canUseSource, inspectSourcePixels != enabled, !enabled || !reducesPreviewForMemoryPressure else { return }
        inspectSourcePixels = enabled
        seek(sample)
    }

    private func drainPreviews(after previousPlayback: Task<Void, Never>? = nil) {
        guard frameTask == nil else { return }
        frameTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.frameTask = nil
                self.previewCacheBufferBytes = self.viewportDecoder.cacheBufferBytes
                if self.pendingPreview != nil {
                    self.drainPreviews()
                } else {
                    self.preparingPreview = false
                }
            }
            await previousPlayback?.value
            while !Task.isCancelled, let request = self.pendingPreview {
                self.pendingPreview = nil
                do {
                    try await self.assignPreview(request)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, request.generation == self.focusGeneration,
                          self.selectionMatches else { continue }
                    self.reportFrameError(error)
                }
            }
        }
    }

    private func assignPreview(_ request: PreviewRequest) async throws {
        var retried = false
        while true {
            try Task.checkCancellation()
            guard request.generation == focusGeneration, selectionMatches else { return }
            do {
                let result = try await viewportDecoder.preview(request)
                try Task.checkCancellation()
                guard request.generation == focusGeneration, selectionMatches else { return }
                try result.version.checkCurrent()
                display(result.preview)
                if let timing = result.timing {
                    observePreview?(request.generation, request.frame.sampleIndex, timing, .now)
                }
                return
            } catch VideoMediaError.sourceChanged where !retried {
                guard request.generation == focusGeneration, selectionMatches, !Task.isCancelled else { return }
                // A file's metadata can change while it is being opened. Discard
                // this frame and let the decoder verify the exact saved source again.
                retried = true
                clearPreviewCache()
            }
        }
    }

    func play() {
        if playing {
            if showingPreviousPreview || previewing == nil { seek(sample) }
            else { stop() }
            return
        }
        guard canUseSource, let source, let saved = recipe, let renderer = studio.renderer else { return }
        let recipe = previewed(saved)
        let previousPreview = frameTask
        let previousPlayback = playTask
        invalidatePreview()
        let from = source.frameIndex.samples[sample]
        let draft = activeDraft
        let lut: CubeLUT?
        let localGrade: FrozenLocalGrade?
        do {
            lut = try studio.lut(for: recipe)
            localGrade = try previewLocalGrade(for: recipe)
        } catch { issue = error.localizedDescription; return }
        inspectSourcePixels = false
        let generation = UUID()
        playGeneration = generation
        playing = true
        playTask = Task { [weak self] in
            guard let self else { return }
            await previousPreview?.value
            await previousPlayback?.value
            do {
                try Task.checkCancellation()
                try await self.viewportDecoder.startPlayback(generation, source: source, at: from.time)
                self.previewCacheBufferBytes = self.viewportDecoder.cacheBufferBytes
                let start = ContinuousClock.now
                while let frame = try await self.viewportDecoder.nextPlayback(generation, recipe: recipe, draft: draft, renderer: renderer,
                                                                              lut: lut, localGrade: localGrade,
                                                                              maxEdge: self.previewMaxEdge) {
                    try Task.checkCancellation()
                    let position = CMTimeGetSeconds(CMTimeSubtract(frame.sample.time, from.time))
                    try await ContinuousClock().sleep(until: start + .milliseconds(Int(position * 1000)))
                    guard self.playGeneration == generation, self.playing, self.selectionMatches else { break }
                    try frame.version.checkCurrent()
                    self.sample = frame.sample.sampleIndex
                    self.display(frame.preview)
                    self.observePlayback?(frame.sample.sampleIndex, .now)
                    self.updateControls(frame.sample, recipe: recipe)
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled, self.playGeneration == generation, self.selectionMatches {
                    self.reportFrameError(error)
                }
            }
            await self.viewportDecoder.endPlayback(generation)
            self.previewCacheBufferBytes = self.viewportDecoder.cacheBufferBytes
            if self.playGeneration == generation {
                self.playGeneration = nil
                self.playTask = nil
                self.playing = false
            }
        }
    }

    func stop() {
        playTask?.cancel()
        playing = false
    }

    private func reportFrameError(_ error: Error) {
        if case VideoMediaError.sourceChanged = error, let clip {
            markSourceUnavailable(clipID: clip.id)
        }
        issue = error.localizedDescription
    }

    private func markSourceUnavailable(clipID: UUID) {
        unavailableSourceClipIDs.insert(clipID)
        status = ""
        stop()
        invalidatePreview()
        clearPreviewCache()
    }

    func invalidatePreview() {
        focusGeneration = UUID()
        pendingPreview = nil
        frameTask?.cancel()
        preparingPreview = false
    }

    func display(_ result: RenderedPreview) {
        image = result.graded
        sourceFrameImage = result.original
        sourcePreview = result.proxy
        displayedSourcePixels = result.sourcePixels
        displayedSample = sample
        displayedGeneration = focusGeneration
        diagnostics = Self.stats(result.diagnostics)
    }

    func setCut() {
        guard selectionMatches, sample > 0, let project, let clip, let state = studio.coordinator else { return }
        var next = cuts
        if next.contains(sample) { next.remove(sample) } else { next.insert(sample) }
        do {
            _ = try state.setShotMap(projectID: project.id, expectedRevision: project.revision,
                                    clipID: clip.id, cutSamples: next.sorted())
            cuts = next
            shotMapDigest = try state.currentShotMap(projectID: project.id, clipID: clip.id)?.digest
            try studio.refreshProject(choose: clip.id)
        } catch { issue = error.localizedDescription }
    }

    func setRangeStart() {
        rangeStart = sample
        rangeStartWasSet = true
        if let rangeEnd, rangeEnd <= sample { self.rangeEnd = nil }
    }
    func setRangeEnd() { if sample >= rangeStart { rangeEnd = sample + 1 } }

    @discardableResult
    func applyGrade() -> Bool {
        guard let draft = activeDraft, let source, let recipe, let clip,
              let project, let state = studio.coordinator else { return false }
        stop()
        do {
            let next = try draft.applying(to: recipe, index: source.frameIndex)
            _ = try state.commitManualGrade(projectID: project.id, expectedRevision: project.revision,
                                           clipID: draft.clipID, baseGradeID: draft.baseGradeID,
                                           recipe: next, label: draft.scope.rawValue + " grade")
            controlDrafts[draft.clipID] = nil
            try studio.refreshProject(choose: clip.id)
            self.clip = studio.clip
            self.recipe = studio.recipe
            status = "Saved \(draft.scope.rawValue.lowercased()) grade"
            seek(sample)
            return true
        } catch { issue = error.localizedDescription; return false }
    }

    func analyze() {
        guard !reducesPreviewForMemoryPressure, canUseSource, let source, let clip, let project,
              let state = studio.coordinator, let worker = studio.worker else { return }
        stop()
        do {
            let bytes = try CanonicalJSON.encode(source.frameIndex)
            let digest = ContentDigest.sha256(bytes)
            let range = try RationalRange(start: RationalTime(source.frameIndex.coverage.start),
                                          end: RationalTime(source.frameIndex.coverage.end))
            let ticket = try state.beginJob(projectID: project.id, expectedRevision: project.revision,
                                            method: "analysis.shots", input: bytes)
            let input = WorkerScope(jobID: ticket.jobID, attemptID: ticket.attemptID,
                projectID: project.id, revision: project.revision, sourceAssetID: clip.sourceAssetID,
                sourceDigest: source.sha256, clipInstanceID: clip.id, mappingID: clip.mappingID,
                gradeID: clip.workingGradeID, themeID: project.themeID, themeVersionID: project.themeVersionID,
                sourceRange: range)
            launchOperation(status: "Analyzing shot boundaries…", ticket: ticket) { scoped, id in
                let run = Task.detached(priority: .userInitiated) {
                    try await Self.shotAnalysis(source: source, scope: input, digest: digest, worker: worker)
                }
                let result = try await withTaskCancellationHandler { try await run.value } onCancel: { run.cancel() }
                try scoped.checkOperation(id)
                guard scoped.selectionMatches else { throw CancellationError() }
                let manifest = try CanonicalJSON.encode(result)
                guard try state.finishJob(ticket, output: manifest) == .succeeded else {
                    throw VideoMediaError.read("The shot analysis is outdated. Detect shots again to review this edit.")
                }
                let detected = Set((result["cuts"]?.arrayValue ?? []).compactMap { cut -> Int? in
                    guard case let .number(index) = cut["sample_index"] else { return nil }
                    return Int(exactly: index)
                })
                _ = try state.setShotMap(projectID: project.id, expectedRevision: project.revision, clipID: clip.id,
                                         cutSamples: detected.sorted(), analysisManifest: manifest)
                scoped.cuts = detected
                scoped.shotMapDigest = try state.currentShotMap(projectID: project.id, clipID: clip.id)?.digest
                try scoped.studio.refreshProject(choose: clip.id)
                scoped.status = "\(detected.count + 1) proposed shots · review cuts"
            }
        } catch { issue = error.localizedDescription }
    }

    /// What would be lost if the running operation stopped.
    enum OperationStake: Equatable {
        /// Opening a saved clip, which can simply be opened again.
        case nothing
        /// A new video being added to a project.
        case importing(project: UUID?)
        case work
    }

    private var isImportingIntoOpenProject: Bool {
        guard operation != nil, case .importing(let owner) = operationStake else { return false }
        return owner == studio.project?.id
    }

    func launchOperation(status: String, ticket: JobTicket? = nil, keepsRunning stake: OperationStake = .work,
                         action: @escaping @MainActor (VideoStudio, UUID) async throws -> Void) {
        let previous = operation
        cancel()
        let state = studio.coordinator
        let generation = UUID()
        operationGeneration = generation
        operationJob = ticket
        operationStake = stake
        self.status = status
        operation = Task { [weak self] in
            defer {
                if let self, self.operationGeneration == generation {
                    self.operation = nil
                    self.operationJob = nil
                    self.operationGeneration = nil
                }
            }
            do {
                await previous?.value
                guard let self else { throw CancellationError() }
                try self.checkOperation(generation)
                try await action(self, generation)
            } catch {
                let cancelled = Task.isCancelled || error is CancellationError
                if let ticket, let state {
                    if cancelled { _ = try? state.cancelJob(ticket) }
                    _ = try? state.finishJob(ticket, error: error.localizedDescription)
                }
                if !cancelled, let self, self.operationGeneration == generation {
                    self.issue = error.localizedDescription
                }
            }
        }
    }

    func checkOperation(_ generation: UUID) throws {
        try Task.checkCancellation()
        guard operationGeneration == generation else { throw CancellationError() }
    }

    func bindReservedExport(_ ticket: JobTicket) {
        // A retry hands off ownership from source verification to the reserved attempt.
        // Its verification task must no longer clear the export when it returns.
        operationGeneration = nil
        operationJob = ticket
        operationStake = .work
    }

    func cancel() {
        if let operationJob { _ = try? studio.coordinator?.cancelJob(operationJob) }
        if operation != nil { status = "Cancelled" }
        operationGeneration = nil
        operation?.cancel()
        operation = nil
        operationJob = nil
    }

    @discardableResult
    private func updateControls(_ frame: VideoFrameSample, recipe: RecipeV1) -> RecipeV1 {
        let saved = recipe.resolved(at: frame.pts)
        let adjusted = activeDraft?.preview(saved, at: frame) ?? saved
        shape = ClipShape(curve: adjusted.globalOps.curve, shadowRGB: adjusted.globalOps.shadowRGB,
                          highlightRGB: adjusted.globalOps.highlightRGB)
        exposure = adjusted.globalOps.exposureEV
        saturation = adjusted.globalOps.saturation
        warmth = adjusted.globalOps.warmth
        tint = adjusted.globalOps.tint
        contrast = adjusted.globalOps.contrast
        return adjusted
    }

    struct RenderedPreview: Sendable {
        let proxy: StillImage
        let original: CGImage
        let graded: CGImage
        let diagnostics: RenderDiagnostics
        let sourcePixels: Bool
    }

    private func previewLocalGrade(for recipe: RecipeV1) throws -> FrozenLocalGrade? {
        guard recipe.hasSpatialEdits else {
            localPreview = nil
            return nil
        }
        guard let gradeID = clip?.workingGradeID, let state = studio.coordinator,
              let source, let sourceFrameIndexDigest else {
            throw VideoMediaError.read("The local grade's saved source is unavailable.")
        }
        let plan: FrozenLocalGrade
        if let localPreview, localPreview.gradeID == gradeID {
            plan = localPreview.plan
        } else {
            plan = try state.previewLocalGrade(gradeID: gradeID)
        }
        try plan.validatePreview(recipe: recipe, sourceDigest: source.sha256, frameIndexDigest: sourceFrameIndexDigest)
        localPreview = (gradeID, plan)
        return plan
    }

    nonisolated static func renderGradedVideoFrame(
        _ pixels: [Float], width: Int, height: Int, recipe: RecipeV1, renderer: ColorRenderer,
        lut: CubeLUT?, frame: VideoFrameSample?, localGrade: FrozenLocalGrade?,
        viewProfile: ColorProfile? = nil, finalWorkingLinear: Bool = false
    ) throws -> RenderedFrame {
        guard recipe.hasSpatialEdits else {
            return try renderer.render(pixels, width: width, height: height, recipe: recipe, lut: lut,
                                       viewProfile: viewProfile, finalWorkingLinear: finalWorkingLinear)
        }
        guard let frame, let localGrade else {
            throw VideoMediaError.read("The local grade's mask bindings are unavailable.")
        }
        if !recipe.appearanceLocks.isEmpty {
            return try AppearanceLockFrameRenderer.render(pixels, width: width, height: height, recipe: recipe,
                renderer: renderer, lut: lut, time: frame.pts, sampleIndex: frame.sampleIndex, plan: localGrade,
                viewProfile: viewProfile, finalWorkingLinear: finalWorkingLinear)
        }
        let layers = try localGrade.samples(at: frame.pts, sampleIndex: frame.sampleIndex).map {
            try ResolvedLocalColorLayer(operations: $0.operations, opacity: $0.opacity,
                maskWidth: $0.width, maskHeight: $0.height, maskUInt16LE: $0.coverage, placement: $0.placement)
        }
        return try renderer.render(pixels, width: width, height: height, recipe: recipe,
            sourceTime: frame.pts, localLayers: layers, lut: lut, viewProfile: viewProfile,
            finalWorkingLinear: finalWorkingLinear)
    }

    nonisolated static func renderPreview(
        _ rgba: [Float], source: VideoSource, recipe: RecipeV1, renderer: ColorRenderer, lut: CubeLUT?,
        sourcePixels: Bool = false, frame: VideoFrameSample? = nil, localGrade: FrozenLocalGrade? = nil,
        maxEdge: Int = 1280
    ) throws -> RenderedPreview {
        let proxy = VideoMedia.preview(rgba, source: source, maxEdge: maxEdge)
        return try renderPreview(proxy: proxy, recipe: recipe, renderer: renderer, lut: lut,
            inspection: sourcePixels ? (rgba, source.orientedWidth, source.orientedHeight) : nil,
            frame: frame, localGrade: localGrade,
            lockedSource: recipe.appearanceLocks.isEmpty || sourcePixels ? nil : (rgba, source))
    }

    nonisolated static func renderPreview(
        proxy: StillImage, recipe: RecipeV1, renderer: ColorRenderer, lut: CubeLUT?,
        inspection: (pixels: [Float], width: Int, height: Int)? = nil,
        frame: VideoFrameSample? = nil, localGrade: FrozenLocalGrade? = nil,
        lockedSource: (pixels: [Float], source: VideoSource)? = nil
    ) throws -> RenderedPreview {
        var ungraded = recipe
        ungraded.globalOps = .identity
        ungraded.globalLUT = nil
        ungraded.localLayers = []
        ungraded.appearanceLocks = []
        let pixels = inspection?.pixels ?? proxy.rgba
        let width = inspection?.width ?? proxy.width
        let height = inspection?.height ?? proxy.height
        let original: CGImage
        do {
            let old = try renderer.render(pixels, width: width, height: height, recipe: ungraded, viewProfile: .sRGB)
            original = try StillMedia.displayImage(old.rgba, width: width, height: height)
        }
        try Task.checkCancellation()
        let result = try renderVideoPreviewGrade(pixels, width: width, height: height, recipe: recipe,
            renderer: renderer, lut: lut, frame: frame, localGrade: localGrade, lockedSource: lockedSource)
        return try RenderedPreview(proxy: proxy, original: original,
                                   graded: StillMedia.displayImage(result.rgba, width: width, height: height),
                                   diagnostics: result.diagnostics, sourcePixels: inspection != nil)
    }

    nonisolated static func renderVideoPreviewGrade(
        _ pixels: [Float], width: Int, height: Int, recipe: RecipeV1, renderer: ColorRenderer, lut: CubeLUT?,
        frame: VideoFrameSample?, localGrade: FrozenLocalGrade?, lockedSource: (pixels: [Float], source: VideoSource)?
    ) throws -> (rgba: [Float], diagnostics: RenderDiagnostics) {
        if let lockedSource {
            let source = lockedSource.source
            let rendered = try renderGradedVideoFrame(lockedSource.pixels, width: source.orientedWidth,
                height: source.orientedHeight, recipe: recipe, renderer: renderer, lut: lut, frame: frame,
                localGrade: localGrade, viewProfile: .sRGB)
            let proxy = VideoMedia.preview(rendered.rgba, source: source, maxEdge: max(width, height), profile: .sRGB)
            return (proxy.rgba, rendered.diagnostics)
        }
        let rendered = try renderGradedVideoFrame(pixels, width: width, height: height, recipe: recipe,
            renderer: renderer, lut: lut, frame: frame, localGrade: localGrade, viewProfile: .sRGB)
        return (rendered.rgba, rendered.diagnostics)
    }

    nonisolated static func stats(_ diagnostics: RenderDiagnostics) -> String {
        let percent = (diagnostics.clippedFraction * 100).formatted(.number.precision(.fractionLength(2)))
        return "Grade clipped pixels \(percent)% · source-range channels \(diagnostics.inputRangeClipped)"
    }

    nonisolated static func shotAnalysis(source: VideoSource, scope: WorkerScope, digest: String, worker: WorkerClient) async throws -> JSONValue {
        let session = try await VideoMedia.openFrameSource(source)
        var histogramInputs: [WorkerInput] = []
        var sequence = 0
        while sequence < source.frameIndex.samples.count {
            try Task.checkCancellation()
            var inputs: [WorkerInput] = []
            var frames: [JSONValue] = []
            let stop = min(sequence + 120, source.frameIndex.samples.count)
            for index in sequence..<stop {
                guard let buffer = try session.frame(), buffer.pts == source.frameIndex.samples[index].time else {
                    throw VideoMediaError.read("Decoded analysis sample does not match its exact presentation time.")
                }
                let sample = source.frameIndex.samples[index]
                let proxy = VideoMedia.preview(buffer.rgba, source: source, maxEdge: 160)
                let input = WorkerInput(filename: "frame-\(index).rgba", bytes: proxy.floatData,
                    mediaType: "application/x-themegrade-rgbaf32le", role: "source")
                inputs.append(input)
                frames.append(.object(["sample_index": .number(Double(index)), "pts": try CanonicalJSON.value(sample.pts),
                    "duration": try CanonicalJSON.value(sample.duration),
                    "image": input.image(width: proxy.width, height: proxy.height, profile: .rec709)]))
            }
            let payload = JSONValue.object(["frame_index_digest": .string(digest), "frames": .array(frames)])
            if sequence == 0, stop == source.frameIndex.samples.count {
                return try worker.run(method: "analysis.shots", scope: scope, payload: payload, inputs: inputs)
            }
            let result = try worker.run(method: "analysis.shot_histograms", scope: scope, payload: payload, inputs: inputs)
            histogramInputs.append(WorkerInput(filename: "hist-\(sequence).json", bytes: try CanonicalJSON.encode(result),
                                               mediaType: "application/json", role: "descriptor"))
            sequence = stop
        }
        return try worker.run(method: "analysis.shots", scope: scope, payload: .object([
            "frame_index_digest": .string(digest), "histogram_artifacts": .array(histogramInputs.map(\.reference))
        ]), inputs: histogramInputs)
    }
}


struct PreviewRenderTiming: Sendable {
    let sourceReady: ContinuousClock.Instant
    let imageReady: ContinuousClock.Instant
    let reusedProxy: Bool
}

private struct PreviewRequest: Sendable {
    let generation: UUID
    let cacheGeneration: UUID
    let source: VideoSource
    let frameIndexDigest: String
    let frame: VideoFrameSample
    let recipe: RecipeV1
    let renderer: ColorRenderer
    let lut: CubeLUT?
    let localGrade: FrozenLocalGrade?
    let sourcePixels: Bool
    let maxEdge: Int
    let allowsLockedInputCache: Bool
    let measure: Bool
    let observeDecoded: (@MainActor @Sendable () -> Void)?
}

private actor VideoViewportDecoder {
    private struct LockedInput: Sendable {
        struct Key: Equatable {
            let clipID: UUID
            let sourceID: UUID
            let sourceURL: URL
            let sourceDigest: String
            let frameIndexDigest: String
            let frame: VideoFrameSample
            let width: Int
            let height: Int
            let orientation: Int
            let decoderPixelFormat: OSType
            let colorFormat: VideoColorFormat

            init(_ request: PreviewRequest) {
                clipID = request.recipe.clipInstanceID
                sourceID = request.recipe.sourceAssetID
                sourceURL = request.source.url
                sourceDigest = request.source.sha256
                frameIndexDigest = request.frameIndexDigest
                frame = request.frame
                width = request.source.width
                height = request.source.height
                orientation = request.source.orientation
                decoderPixelFormat = request.source.decoderPixelFormat
                colorFormat = request.source.colorFormat
            }
        }

        // Count the two Float32 buffers conservatively even if a small proxy shares backing storage.
        static let maxFloatCount = 64 * 1024 * 1024 / MemoryLayout<Float>.stride
        let key: Key
        let sourceRGBA: [Float]
        let proxy: StillImage
    }

    private struct RecentProxy: Sendable {
        let sourceDigest: String
        let colorFormat: VideoColorFormat
        let pts: RationalTime
        let image: StillImage
    }

    private struct PreviewCache: Sendable {
        let generation = UUID()
        var lockedInput: LockedInput?
        var recentProxy: RecentProxy?

        var bufferBytes: Int {
            let source = lockedInput?.sourceRGBA.count ?? 0
            let lockedProxy = lockedInput?.proxy.rgba.count ?? 0
            let proxy = recentProxy?.image.rgba.count ?? 0
            return (source + lockedProxy + proxy) * MemoryLayout<Float>.stride
        }
    }

    // A request captures the epoch when queued. The lock lets clear advance it without waiting for decode.
    private let cache = OSAllocatedUnfairLock(initialState: PreviewCache())
    private var sourceVerifier = VideoPreviewSourceVerifier()
    private var playback: (generation: UUID, source: VideoSource, version: VideoSourceVersion, reader: VideoFrameSource)?

    nonisolated var cacheGeneration: UUID { cache.withLock { $0.generation } }
    nonisolated var cacheBufferBytes: Int { cache.withLock { $0.bufferBytes } }

    nonisolated func clearPreviewCache() {
        cache.withLock { $0 = PreviewCache() }
    }

    func preview(_ request: PreviewRequest) async throws
        -> (preview: VideoStudio.RenderedPreview, timing: PreviewRenderTiming?, version: VideoSourceVersion) {
        try Task.checkCancellation()
        let version = try sourceVerifier.verify(request.source)
        func run(reusedProxy: Bool, render: () throws -> VideoStudio.RenderedPreview) throws
            -> (VideoStudio.RenderedPreview, PreviewRenderTiming?, VideoSourceVersion) {
            let ready = request.measure ? ContinuousClock.now : nil
            let preview = try render()
            try version.checkCurrent()
            return (preview, ready.map { PreviewRenderTiming(sourceReady: $0, imageReady: .now, reusedProxy: reusedProxy) }, version)
        }

        let lockedKey = request.allowsLockedInputCache && !request.sourcePixels && !request.recipe.appearanceLocks.isEmpty
            && version.matchesInspection ? LockedInput.Key(request) : nil
        let inputs: (locked: LockedInput?, recent: RecentProxy?) = cache.withLock { current in
            guard current.generation == request.cacheGeneration else {
                return (nil, nil)
            }
            if let lockedKey, let locked = current.lockedInput, locked.key == lockedKey {
                return (locked, nil)
            }
            current.lockedInput = nil
            guard version.matchesInspection, !request.sourcePixels, request.recipe.appearanceLocks.isEmpty,
                  let recent = current.recentProxy, recent.sourceDigest == request.source.sha256,
                  recent.colorFormat == request.source.colorFormat,
                  recent.pts == request.frame.pts else { return (nil, nil) }
            return (nil, recent)
        }
        if let lockedInput = inputs.locked {
            return try run(reusedProxy: true) {
                try VideoStudio.renderPreview(proxy: lockedInput.proxy, recipe: request.recipe,
                    renderer: request.renderer, lut: request.lut, frame: request.frame, localGrade: request.localGrade,
                    lockedSource: (lockedInput.sourceRGBA, request.source))
            }
        }
        if let recentProxy = inputs.recent {
            return try run(reusedProxy: true) {
                try VideoStudio.renderPreview(proxy: recentProxy.image, recipe: request.recipe,
                    renderer: request.renderer, lut: request.lut, frame: request.frame, localGrade: request.localGrade)
            }
        }
        let reader = try await VideoMedia.openFrameSource(request.source, startingAt: request.frame.time)
        try version.checkCurrent()
        while let frame = try reader.frame() {
            try Task.checkCancellation()
            if frame.pts < request.frame.time { continue }
            guard frame.pts == request.frame.time else {
                throw VideoMediaError.read("The exact requested sample was not decoded.")
            }
            if let observeDecoded = request.observeDecoded { await observeDecoded() }
            try version.checkCurrent()
            let result = try run(reusedProxy: false) {
                try VideoStudio.renderPreview(frame.rgba, source: request.source, recipe: request.recipe,
                    renderer: request.renderer, lut: request.lut, sourcePixels: request.sourcePixels,
                    frame: request.frame, localGrade: request.localGrade, maxEdge: request.maxEdge)
            }
            try Task.checkCancellation()
            let canCacheLocked = lockedKey != nil
                && frame.rgba.count + result.0.proxy.rgba.count <= LockedInput.maxFloatCount
            cache.withLock { current in
                guard current.generation == request.cacheGeneration else { return }
                if canCacheLocked, let lockedKey {
                    current.lockedInput = LockedInput(key: lockedKey, sourceRGBA: frame.rgba, proxy: result.0.proxy)
                } else if version.matchesInspection, request.recipe.appearanceLocks.isEmpty {
                    current.recentProxy = RecentProxy(sourceDigest: request.source.sha256,
                                                       colorFormat: request.source.colorFormat,
                                                       pts: request.frame.pts, image: result.0.proxy)
                }
            }
            return result
        }
        try version.checkCurrent()
        throw VideoMediaError.read("The selected presentation sample is missing.")
    }

    func startPlayback(_ generation: UUID, source: VideoSource, at time: CMTime) async throws {
        cache.withLock { $0.lockedInput = nil }
        let version = try sourceVerifier.verify(source)
        let reader = try await VideoMedia.openFrameSource(source, startingAt: time)
        try version.checkCurrent()
        try Task.checkCancellation()
        playback = (generation, source, version, reader)
    }

    func nextPlayback(_ generation: UUID, recipe: RecipeV1, draft: VideoControlDraft?, renderer: ColorRenderer,
                      lut: CubeLUT?, localGrade: FrozenLocalGrade?, maxEdge: Int)
        throws -> (sample: VideoFrameSample, preview: VideoStudio.RenderedPreview, version: VideoSourceVersion)? {
        try Task.checkCancellation()
        guard let active = playback, active.generation == generation else { return nil }
        try active.version.checkCurrent()
        let decoded = try active.reader.frame()
        try active.version.checkCurrent()
        guard let frame = decoded else { return nil }
        let source = active.source
        guard let entry = source.frameIndex.containing(frame.pts), entry.time == frame.pts else {
            throw VideoMediaError.read("Playback decode differs from the presentation index.")
        }
        let saved = recipe.resolved(at: entry.pts)
        let adjusted = draft?.preview(saved, at: entry) ?? saved
        let result = try VideoStudio.renderPreview(frame.rgba, source: source, recipe: adjusted,
                                                   renderer: renderer, lut: lut, frame: entry, localGrade: localGrade,
                                                   maxEdge: maxEdge)
        return (entry, result, active.version)
    }

    func endPlayback(_ generation: UUID) {
        if playback?.generation == generation { playback = nil }
    }
}
