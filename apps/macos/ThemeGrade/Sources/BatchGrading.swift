import Foundation
import Observation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

/// How a photo batch changes each photo's grade (N6).
enum PhotoBatchMode: String, CaseIterable, Identifiable {
    case sameGrade = "Apply the same grade"
    case matchReference = "Match each to the reference"
    case copyMood = "Copy the reference’s mood"
    case useStyle = "Use a style"

    var id: Self { self }
}

/// File formats for Export Selected Photos. They are the single-photo still presets.
enum PhotoBatchFormat: String, CaseIterable, Identifiable {
    case png = "PNG, 16-bit"
    case jpeg = "JPEG"
    case jpegOnBlack = "JPEG on black"
    case jpegOnWhite = "JPEG on white"

    var id: Self { self }
    var preset: StillExportPreset { self == .png ? .png : .jpeg }

    var background: [Double]? {
        switch self {
        case .png, .jpeg: nil
        case .jpegOnBlack: [0, 0, 0]
        case .jpegOnWhite: [1, 1, 1]
        }
    }
}

/// Progress of one batch. Photos are graded or exported one at a time, each on its own,
/// so one failure never stops the rest and Cancel stops after the photo in progress.
@MainActor @Observable
final class PhotoBatch {
    enum Kind: Equatable {
        case grade(PhotoBatchMode)
        case export(folder: URL)
    }

    enum Status: Equatable {
        case waiting
        case working
        case done(String)
        case failed(String)
        case skipped(String)
        case cancelled
    }

    struct Item: Identifiable, Equatable {
        /// The photo's place in the media list.
        let id: UUID
        let name: String
        /// The photo's number among the photos in this batch, used by `{number}` in export names.
        let number: Int
        var status: Status
        /// The new working version this batch saved.
        var gradeID: UUID?
        /// The published file and the export job that holds its receipt.
        var output: URL?
        var ticket: JobTicket?
    }

    /// What one photo produced.
    struct Outcome {
        var detail: String
        var gradeID: UUID?
        var output: URL?
        var ticket: JobTicket?
    }

    let kind: Kind
    let projectID: UUID
    private(set) var items: [Item]
    private(set) var stopping = false
    private(set) var isRunning = true
    fileprivate(set) var task: Task<Void, Never>?
    /// Export names already used in this batch, so two photos called the same never collide.
    fileprivate var reservedNames = Set<String>()

    init(kind: Kind, projectID: UUID, items: [Item]) {
        self.kind = kind
        self.projectID = projectID
        self.items = items
    }

    var photoCount: Int { items.filter { if case .skipped = $0.status { false } else { true } }.count }
    var doneCount: Int { items.filter { if case .done = $0.status { true } else { false } }.count }
    var failedCount: Int { items.filter { if case .failed = $0.status { true } else { false } }.count }
    var skippedCount: Int { items.filter { if case .skipped = $0.status { true } else { false } }.count }
    var cancelledCount: Int { items.filter { $0.status == .cancelled }.count }
    var remainingCount: Int { items.filter { $0.status == .waiting || $0.status == .working }.count }

    var title: String {
        switch kind {
        case .grade(.sameGrade): isRunning ? "Applying the same grade" : "Same grade applied"
        case .grade(.matchReference): isRunning ? "Matching each photo to the reference" : "Matching finished"
        case .grade(.copyMood): isRunning ? "Copying the mood to each photo" : "Mood copied"
        case .grade(.useStyle): isRunning ? "Using the style on each photo" : "Style used"
        case .export: isRunning ? "Exporting photos" : "Export finished"
        }
    }

    var summary: String {
        let verb = if case .export = kind { "Exported" } else { "Graded" }
        var parts = ["\(verb) \(doneCount) of \(photoCount) photos"]
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        if cancelledCount > 0 { parts.append("\(cancelledCount) not started") }
        return parts.joined(separator: " · ")
    }

    /// Stops after the photo in progress. Finished photos keep their new versions or exported files.
    func cancel() {
        guard isRunning else { return }
        stopping = true
    }

    /// Waits for the whole batch, including the final library refresh.
    func finished() async { await task?.value }

    fileprivate func begin(_ index: Int) { items[index].status = .working }

    fileprivate func finish(_ index: Int, with outcome: Outcome) {
        items[index].status = .done(outcome.detail)
        items[index].gradeID = outcome.gradeID
        items[index].output = outcome.output
        items[index].ticket = outcome.ticket
    }

    fileprivate func fail(_ index: Int, _ reason: String) { items[index].status = .failed(reason) }

    fileprivate func end() {
        for index in items.indices where items[index].status == .waiting || items[index].status == .working {
            items[index].status = .cancelled
        }
        isRunning = false
    }
}

/// Export file names from a pattern such as `{name}-graded`.
enum PhotoBatchNaming {
    static let defaultPattern = "{name}-graded"

    /// `{name}` is the photo's name without its extension; `{number}` is its place in the batch.
    static func stem(pattern: String, photoName: String, number: Int, count: Int) -> String {
        let name = (photoName as NSString).deletingPathExtension
        let digits = String(max(count, 1)).count
        let padded = String(repeating: "0", count: max(0, digits - String(number).count)) + String(number)
        var stem = pattern.replacingOccurrences(of: "{name}", with: name)
            .replacingOccurrences(of: "{number}", with: padded)
        stem = String(stem.unicodeScalars.map { scalar -> Character in
            if scalar == "/" || scalar == ":" { return "-" }
            return CharacterSet.controlCharacters.contains(scalar) ? " " : Character(scalar)
        })
        stem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        while stem.hasPrefix(".") { stem.removeFirst() }
        if stem.isEmpty { stem = name.isEmpty ? "Photo \(padded)" : name }
        // Leave room for a numbered suffix and the extension within the 255-byte file name limit.
        while stem.utf8.count > 200 { stem.removeLast() }
        return stem
    }

    /// The first name that is neither in the folder nor already used by this batch. Nothing is ever replaced.
    static func unusedURL(in folder: URL, stem: String, extension suffix: String, taken: inout Set<String>) -> URL {
        var candidate = "\(stem).\(suffix)"
        var counter = 2
        while taken.contains(candidate.lowercased()) || exists(folder.appending(path: candidate)) {
            candidate = "\(stem)-\(counter).\(suffix)"
            counter += 1
        }
        taken.insert(candidate.lowercased())
        return folder.appending(path: candidate)
    }

    private static func exists(_ url: URL) -> Bool {
        // Do not follow links: a dangling link still occupies the name.
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }
}

private enum PhotoBatchIssue: LocalizedError {
    case video
    case themeRule

    var errorDescription: String? {
        switch self {
        case .video: "Videos aren't included. Grade and export videos one at a time."
        case .themeRule: "The match breaks a rule in the current theme, so it wasn't applied."
        }
    }
}

extension Studio {
    /// Clips with these IDs, in media order.
    func mediaItems(_ ids: Set<UUID>) -> [ClipRecord] { clips.filter { ids.contains($0.id) } }

    /// A batch needs the saved state of the open photo and the job lanes to itself.
    var photoBatchBlocker: String? {
        if coordinator == nil || project == nil { return "Open a project first." }
        if photoBatch?.isRunning == true { return "Another batch is still running." }
        if isBusy || nativeExport != nil || isImporting || linkingExternalOriginal {
            return "Wait for the current task to finish."
        }
        if draft != nil { return "Save or discard the changes to the open photo first." }
        if liveStyle != nil { return "Keep or discard the style on the open photo first." }
        if liveLook != nil || activeCandidate != nil || pendingStillRegionFit != nil {
            return liveLook != nil || (activeCandidate != nil && liveMatchGradeID != nil)
                ? "Keep or discard the match on the open photo first."
                : "Finish the preview on the open photo first: use it or go back."
        }
        return nil
    }

    var canStartPhotoBatch: Bool { photoBatchBlocker == nil }

    /// Names of these photos whose current grade has regions or protected areas.
    func photosWithSpatialEdits(_ items: [ClipRecord]) -> [String] {
        guard let coordinator else { return [] }
        return items.compactMap { item in
            guard mediaLibrary[item.sourceAssetID]?.mediaKind == .still,
                  (try? coordinator.recipe(gradeID: item.workingGradeID).hasSpatialEdits) == true else { return nil }
            return clipName(item)
        }
    }

    /// Gives each selected photo a new working version. **Apply the same grade** copies the open photo's
    /// saved global adjustments and LUT; **Match each to the reference** runs Match to Reference on every
    /// photo separately; **Copy the reference’s mood** brings its light and colours to each one; **Use a style** adapts one saved style to each photo. Regions and protected areas stay with
    /// their own photo. Nothing is approved or taught.
    @discardableResult
    func applyToPhotos(_ ids: Set<UUID>, mode: PhotoBatchMode, strength: Double? = nil, style: BatchStyle? = nil,
                       run: AnalysisRunner? = nil) -> PhotoBatch? {
        if let blocker = photoBatchBlocker {
            error = blocker
            return nil
        }
        return startGradeBatch(ids, mode: mode, strength: strength, style: style, run: run)
    }

    private func startGradeBatch(_ ids: Set<UUID>, mode: PhotoBatchMode, strength: Double?, style: BatchStyle?,
                                 run: AnalysisRunner?) -> PhotoBatch? {
        guard let coordinator, let project else { return nil }
        let work: @MainActor (Studio, ClipRecord, AssetRecord) async throws -> PhotoBatch.Outcome
        var excluded: UUID?
        switch mode {
        case .sameGrade:
            guard let source = recipe, let sourceClip = clip, asset?.mediaKind == .still,
                  source.clipInstanceID == sourceClip.id else {
                error = "Open the photo whose grade you want to copy."
                return nil
            }
            excluded = sourceClip.id
            let label = String("Same grade as \(clipName(sourceClip))".prefix(120))
            work = { studio, clip, asset in
                try await studio.batchCopyGrade(source, label: label, clip: clip, asset: asset,
                                                projectID: project.id, state: coordinator)
            }
        case .matchReference:
            guard let reference, let primaryReference else {
                error = "Choose a reference in Match first."
                return nil
            }
            guard run != nil || worker != nil else {
                error = WorkerError.unavailable.localizedDescription
                return nil
            }
            let match = BatchMatch(reference: reference, referenceID: primaryReference.id, allowed: facets,
                                   strength: strength ?? self.strength, run: run)
            work = { studio, clip, asset in
                try await studio.batchMatch(match, clip: clip, asset: asset, projectID: project.id, state: coordinator)
            }
        case .copyMood:
            guard let reference else {
                error = "Choose a reference in Match first."
                return nil
            }
            work = { studio, clip, asset in
                try await studio.batchCopyMood(reference, strength: strength ?? 1, clip: clip, asset: asset,
                                               projectID: project.id, state: coordinator)
            }
        case .useStyle:
            guard let style else {
                error = "Choose a style first."
                return nil
            }
            do {
                let lut = try styleCube(style.style).reference()
                work = { studio, clip, asset in
                    try await studio.batchUseStyle(style, lut: lut, strength: strength ?? 1, clip: clip, asset: asset,
                                                   projectID: project.id, state: coordinator)
                }
            } catch {
                self.error = error.localizedDescription
                return nil
            }
        }
        let batch = PhotoBatch(kind: .grade(mode), projectID: project.id,
                               items: batchItems(mediaItems(ids).filter { $0.id != excluded }))
        guard batch.photoCount > 0 else {
            error = "Select at least one other photo."
            return nil
        }
        runPhotoBatch(batch, state: coordinator, work: work)
        return batch
    }

    /// Exports each selected photo's current version into one folder through the still publication
    /// journal, so every file gets its own receipt. Existing files are never replaced.
    @discardableResult
    func exportPhotos(_ ids: Set<UUID>, to folder: URL, format: PhotoBatchFormat,
                      naming pattern: String = PhotoBatchNaming.defaultPattern,
                      beforePublication: (@MainActor (Int, URL) throws -> Void)? = nil) -> PhotoBatch? {
        if let blocker = photoBatchBlocker {
            error = blocker
            return nil
        }
        guard let coordinator, let project else { return nil }
        do {
            try NativeCapabilities.requireExport(preset: format.preset.rawValue)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
        let batch = PhotoBatch(kind: .export(folder: folder), projectID: project.id, items: batchItems(mediaItems(ids)))
        guard batch.photoCount > 0 else {
            error = "Select at least one photo."
            return nil
        }
        let count = batch.photoCount
        let needed = batch.items.compactMap { item in clips.first { $0.id == item.id }.flatMap { mediaLibrary[$0.sourceAssetID] } }
            .filter { $0.mediaKind == .still }.reduce(0) { $0 + DiskSpace.photo(format.preset, width: $1.width, height: $1.height) }
        if let full = DiskSpace.issue(needed: needed, at: folder, free: freeSpace) {
            error = full
            return nil
        }
        runPhotoBatch(batch, state: coordinator) { [weak batch] studio, clip, asset in
            guard let batch, let item = batch.items.first(where: { $0.id == clip.id }) else { throw CancellationError() }
            let stem = PhotoBatchNaming.stem(pattern: pattern, photoName: asset.name, number: item.number, count: count)
            let target = PhotoBatchNaming.unusedURL(in: folder, stem: stem, extension: format.preset.fileExtension,
                                                    taken: &batch.reservedNames)
            return try await studio.batchExport(format, to: target, clip: clip, asset: asset, projectID: project.id,
                                                state: coordinator) { staged in try beforePublication?(item.number, staged) }
        }
        return batch
    }

    private func batchItems(_ chosen: [ClipRecord]) -> [PhotoBatch.Item] {
        var number = 0
        return chosen.map { item in
            if mediaLibrary[item.sourceAssetID]?.mediaKind == .video {
                return PhotoBatch.Item(id: item.id, name: clipName(item), number: 0,
                                       status: .skipped(PhotoBatchIssue.video.localizedDescription))
            }
            number += 1
            return PhotoBatch.Item(id: item.id, name: clipName(item), number: number, status: .waiting)
        }
    }

    private func runPhotoBatch(_ batch: PhotoBatch, state: ProjectCoordinator,
                     work: @escaping @MainActor (Studio, ClipRecord, AssetRecord) async throws -> PhotoBatch.Outcome) {
        photoBatch = batch
        status = batch.title + "…"
        batch.task = Task { [weak self] in
            for index in batch.items.indices where batch.items[index].status == .waiting {
                guard let self, !batch.stopping, !Task.isCancelled else { break }
                batch.begin(index)
                do {
                    // Read the photo's saved state now. Each photo stands alone, so a failure here stays here.
                    let clip = try state.clip(id: batch.items[index].id)
                    let asset = try state.asset(id: clip.sourceAssetID)
                    guard asset.mediaKind == .still else { throw PhotoBatchIssue.video }
                    batch.finish(index, with: try await work(self, clip, asset))
                } catch {
                    batch.fail(index, error is CancellationError ? "Cancelled" : error.localizedDescription)
                }
                if self.project?.id == batch.projectID, let live = try? state.project(id: batch.projectID) {
                    self.project = live
                }
                await Task.yield()
            }
            batch.end()
            guard let self else { return }
            if self.project?.id == batch.projectID { self.perform { _ in try self.refreshProject() } }
            self.status = batch.summary
        }
    }

    // MARK: - One photo

    private struct BatchMatch {
        let reference: StillImage
        let referenceID: UUID
        let allowed: Set<ReferenceFacet>
        let strength: Double
        let run: AnalysisRunner?
    }

    private static func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        let work = Task.detached(priority: .userInitiated, operation: body)
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    private func batchCopyGrade(_ source: RecipeV1, label: String, clip: ClipRecord, asset: AssetRecord,
                                projectID: UUID, state: ProjectCoordinator) async throws -> PhotoBatch.Outcome {
        let library = SourceLibrary(state)
        // A version for a photo whose original is damaged or missing could never be shown or exported.
        try await Self.offMain { try library.verifyOriginal(asset) }
        let base = try state.recipe(gradeID: clip.workingGradeID)
        var next = base
        next.globalOps = source.globalOps
        next.globalLUT = source.globalLUT
        guard next != base else { return PhotoBatch.Outcome(detail: "Already has this grade") }
        try next.validated()
        let live = try state.project(id: projectID)
        let receipt = try state.commitManualGrade(projectID: projectID, expectedRevision: live.revision, clipID: clip.id,
                                                  baseGradeID: clip.workingGradeID, recipe: next, label: label)
        return PhotoBatch.Outcome(detail: "New version saved", gradeID: receipt.gradeID)
    }

    private func batchUseStyle(_ use: BatchStyle, lut: LUTReference, strength: Double, clip: ClipRecord, asset: AssetRecord,
                               projectID: UUID, state: ProjectCoordinator) async throws -> PhotoBatch.Outcome {
        let library = SourceLibrary(state)
        let base = try state.recipe(gradeID: clip.workingGradeID)
        var move: StyleAdapter.Move?
        if use.adapts, let target = use.style.start {
            let plan = base.hasSpatialEdits
                ? try StillGradeFramePlan.load(recipe: base, gradeID: clip.workingGradeID, state: state) : nil
            let cube = try Self.cube(digest: use.style.lutSHA256, in: state)
            // Decode one photo at a time. Measure what the style's table will read on this photo.
            move = try await Self.offMain {
                try LiveStyle.move(for: library.readStill(asset).preview(), recipe: base, plan: plan, toward: target, cube: cube)
            }
        } else {
            try await Self.offMain { try library.verifyOriginal(asset) }
        }
        let next = LiveStyle.recipe(base: base, lut: lut, move: move, strength: strength)
        guard next != base else { return PhotoBatch.Outcome(detail: "Already has this style") }
        try next.validated()
        let live = try state.project(id: projectID)
        let receipt = try state.commitManualGrade(projectID: projectID, expectedRevision: live.revision, clipID: clip.id,
                                                  baseGradeID: clip.workingGradeID, recipe: next,
                                                  label: LiveStyle.label(use.style.name, strength: strength))
        return PhotoBatch.Outcome(detail: move == nil ? "New version saved" : "New version saved, adapted to this photo",
                                  gradeID: receipt.gradeID)
    }

    private func batchCopyMood(_ reference: StillImage, strength: Double, clip: ClipRecord, asset: AssetRecord,
                               projectID: UUID, state: ProjectCoordinator) async throws -> PhotoBatch.Outcome {
        let library = SourceLibrary(state)
        let base = try state.recipe(gradeID: clip.workingGradeID)
        var start = try LiveMatch.unmatchedRecipe(base, gradeID: clip.workingGradeID, state: state)
        start.globalLUT = nil
        let plan = base.hasSpatialEdits
            ? try StillGradeFramePlan.load(recipe: base, gradeID: clip.workingGradeID, state: state) : nil
        // Decode one photo at a time and keep only its table.
        let cube = try await Self.offMain { [start] in
            try MoodMatch.find(sample: library.readStill(asset).preview(), recipe: start, plan: plan, reference: reference)
        }
        let look = try LiveLook(base: base, start: start, cube: cube, lut: cube.reference(),
                                kind: .mood(replacesTable: false), strength: strength)
        let next = look.recipe
        guard next != base else { return PhotoBatch.Outcome(detail: "Already has this mood") }
        try next.validated()
        if next.globalLUT != nil { try storeLUT(cube, in: state) }
        let live = try state.project(id: projectID)
        let receipt = try state.commitManualGrade(projectID: projectID, expectedRevision: live.revision, clipID: clip.id,
                                                  baseGradeID: clip.workingGradeID, recipe: next, label: look.title)
        return PhotoBatch.Outcome(detail: "New version saved", gradeID: receipt.gradeID)
    }

    private func batchMatch(_ match: BatchMatch, clip: ClipRecord, asset: AssetRecord, projectID: UUID,
                            state: ProjectCoordinator) async throws -> PhotoBatch.Outcome {
        let base = try state.recipe(gradeID: clip.workingGradeID)
        let library = SourceLibrary(state)
        // Decode one photo at a time and keep only the preview that Match to Reference fits.
        let sample = try await Self.offMain { try library.readStill(asset).preview() }
        let request = try referenceFitRequest(base: base, gradeID: clip.workingGradeID, sample: sample,
                                              reference: match.reference, referenceID: match.referenceID,
                                              allowed: match.allowed, strength: 1,
                                              version: .scene, state: state)
        let project = try state.project(id: projectID)
        let payload = JSONValue.object(request.fields)
        let ticket = try state.beginJob(projectID: projectID, expectedRevision: project.revision,
                                        method: "reference.fit", input: CanonicalJSON.encode(payload))
        let scope = WorkerScope(jobID: ticket.jobID, attemptID: ticket.attemptID, projectID: projectID,
                                revision: project.revision, sourceAssetID: asset.id, sourceDigest: asset.sha256,
                                clipInstanceID: clip.id, mappingID: clip.mappingID, gradeID: clip.workingGradeID,
                                themeID: project.themeID, themeVersionID: project.themeVersionID)
        let (inputs, run, worker) = (request.inputs, match.run, self.worker)
        let output: JSONValue
        do {
            output = try await Self.offMain {
                if let run { return try run(scope, payload, inputs) }
                guard let worker else { throw WorkerError.unavailable }
                return try worker.run(method: "reference.fit", scope: scope, payload: payload, inputs: inputs)
            }
        } catch {
            _ = try? state.finishJob(ticket, error: error.localizedDescription)
            throw error
        }
        let outcome = try state.finishJob(ticket, output: CanonicalJSON.encode(output))
        guard outcome == .succeeded else {
            throw ContractError.invalid("The match didn't finish because the photo changed.")
        }
        // Fitted at full strength like Match to Reference, then blended to the batch strength (N11).
        let full = try request.version.candidate(from: output)
        try assertValidFacets(base: request.base, fit: full, allowed: match.allowed)
        var fitted = request.start
        fitted.globalOps = LiveMatch.blend(base: request.base, full: full, strength: match.strength)
        guard full != request.base, fitted != base else {
            return PhotoBatch.Outcome(detail: request.version.noChangeMessage(for: output))
        }
        // The same theme rules that filter the Use This candidates.
        let light = try PreferenceFeatures.sourceContext(encodedRGBA: sample.preview(maxEdge: 256).rgba,
                                                         profile: base.inputProfileID).meanLuminance
        let rules = try Self.stillThemeRules(project: project, asset: asset, meanLuminance: light, state: state)
        guard try rules.allSatisfy({ try Self.honors($0, operations: fitted.globalOps) }) else {
            throw PhotoBatchIssue.themeRule
        }
        // Save the fit as a reference-match version, then make it current. Selecting it records no feedback,
        // because nobody looked at this candidate: the batch must not count as a choice the theme learns from.
        let candidate = ProposedGrade(recipe: fitted, label: "Batch match to reference")
        let live = try state.project(id: projectID)
        let receipt = try state.materializeCandidates(projectID: projectID, expectedRevision: live.revision, clipID: clip.id,
            baseGradeID: clip.workingGradeID, candidates: [candidate], provenance: request.version.rawValue,
            referenceFacetsByCandidate: [candidate.id: match.allowed])
        guard let gradeID = receipt.candidateGrades[candidate.id], let revision = receipt.afterRevision else {
            throw WorkerError.protocolFailure
        }
        _ = try state.selectGrade(projectID: projectID, expectedRevision: revision, clipID: clip.id, gradeID: gradeID)
        return PhotoBatch.Outcome(detail: "New version saved", gradeID: gradeID)
    }

    private func batchExport(_ format: PhotoBatchFormat, to target: URL, clip: ClipRecord, asset: AssetRecord,
                             projectID: UUID, state: ProjectCoordinator,
                             beforePublication: @MainActor (URL) throws -> Void) async throws -> PhotoBatch.Outcome {
        let recipe = try state.recipe(gradeID: clip.workingGradeID)
        let project = try state.project(id: projectID)
        let job = try prepareStillExport(format.preset, to: target, background: format.background, project: project,
                                         clip: clip, asset: asset, recipe: recipe, state: state)
        do {
            let verified = try await Self.offMain {
                let digest = try job.render(job.staged)
                return try VerifiedExportFile(staged: job.staged, expectedSHA256: digest)
            }
            try beforePublication(job.staged)
            try state.completeStillExport(job.ticket, verified: verified)
        } catch {
            // The journal removes the private staging folder, so no partial file stays behind.
            // A file that was already published is reconciled and keeps its receipt.
            guard (try? state.failStillExport(job.ticket, reason: error.localizedDescription)) == .succeeded else {
                throw error
            }
        }
        return PhotoBatch.Outcome(detail: target.lastPathComponent, output: target, ticket: job.ticket)
    }
}
