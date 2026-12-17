import AppKit
import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers

struct StillProfileRequest: Sendable {
    let url: URL
    let reference: Bool
    let appendReference: Bool
    var project: ProjectRecord?
    let clipID: UUID?
    let digest: String
    /// Other photos from the same import that need the same answer.
    var more: [StillProfileRequest] = []
    /// What else went wrong in that import, shown once this is answered.
    var note: String?
}

/// Several photos imported in one go.
struct ImportRun: Equatable {
    let id = UUID()
    let total: Int
    var current = 1
}

enum StillImportOutcome {
    /// The photo is in this project, whichever project is open by now.
    case imported(ProjectRecord)
    case failed(String)
    case needsProfile(StillProfileRequest)
    /// Cancelled, or another project was opened.
    case stopped
}

/// How one file's import ended, filled in when its task finishes.
@MainActor
final class StillImportResult {
    var outcome = StillImportOutcome.stopped
}

struct StillIntake: Sendable {
    let url: URL
    let library: Studio.SourceLibrary
    let managed: Bool
    let asReference: Bool
    let appendReference: Bool
    let declareSRGB: Bool
    let expectedDigest: String?
    let project: ProjectRecord?
    let clipID: UUID?

    var development: Data?

    enum Result: Sendable {
        case profile(StillProfileRequest)
        case source(PreparedStillImport, StillImage)
        case reference(PreparedStillImport, Data, Int, Int)
    }

    func prepare() throws -> Result {
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if let expectedDigest, expectedDigest != ContentDigest.sha256(data) {
            throw ContractError.invalid("This file changed. Choose the original again before declaring a profile.")
        }
        let preview: StillImage
        let verified: PreparedStillImport
        let converted: (photo: StillImage, input: String, treatment: String)?
        do {
            converted = development == nil ? try StillMedia.phoneRendition(data, declareSRGB: declareSRGB,
                                                                                fileExtension: url.pathExtension) : nil
        } catch StillMediaError.needsProfile {
            return .profile(StillProfileRequest(url: url, reference: asReference, appendReference: appendReference,
                project: project, clipID: clipID, digest: ContentDigest.sha256(data)))
        }
        if let phone = converted {
            guard let manifest = NativeCapabilities.localRecord() else {
                throw ContractError.unsupported("Wait for the local media capability check before importing.")
            }
            try manifest.requireImport(codec: "png16")
            let bytes = try StillMedia.encode(phone.photo.rgba, width: phone.photo.width,
                                              height: phone.photo.height, preset: .png)
            try Task.checkCancellation()
            let photo = try StillMedia.open(bytes)
            guard photo.width == phone.photo.width, photo.height == phone.photo.height,
                  photo.orientation == 1, !photo.profileWasDeclared else {
                throw ContractError.invalid("The converted SDR photo did not pass verification.")
            }
            let transform = CameraDevelopment.Transform(route: .phonePhoto,
                system: ProcessInfo.processInfo.operatingSystemVersionString,
                profile: phone.treatment, sourceEncoding: phone.input,
                outputEncoding: "sRGB · PNG 16-bit", cubeSHA256: nil, sensor: nil, fps: nil,
                decoderBuildSHA256: nil)
            let record = CameraDevelopment.Record(version: 1, originalSHA256: phone.photo.sourceDigest,
                transformSHA256: ContentDigest.sha256(try CanonicalJSON.encode(transform)), transform: transform,
                outputSHA256: photo.sourceDigest, width: photo.width, height: photo.height, frames: 1,
                frameIndexSHA256: nil, audioChannels: nil)
            var input = StillAssetInput(url: url, width: photo.width, height: photo.height, profile: .sRGB,
                                       managed: true, typeIdentifier: UTType.png.identifier, bitDepth: 16,
                                       expectedSourceDigest: photo.sourceDigest)
            input.development = try CanonicalJSON.encode(record)
            verified = try library.prepare(input, rendition: bytes)
            preview = try photo.preview(checkCancellation: Task.checkCancellation)
        } else {
            let photo: (preview: StillImage, width: Int, height: Int)
            do {
                photo = try NativeCapabilities.readStillForImport(data, declareSRGB: declareSRGB)
            } catch StillMediaError.needsProfile {
                return .profile(StillProfileRequest(url: url, reference: asReference, appendReference: appendReference,
                    project: project, clipID: clipID, digest: ContentDigest.sha256(data)))
            }
            var input = StillAssetInput(url: url, width: photo.width, height: photo.height, profile: .sRGB,
                                       orientation: photo.preview.orientation, managed: managed,
                                       declaredProfile: photo.preview.profileWasDeclared,
                                       expectedSourceDigest: photo.preview.sourceDigest)
            input.development = development
            verified = try library.prepare(input)
            preview = photo.preview
        }
        try Task.checkCancellation()
        if asReference {
            let png = try StillMedia.encode(preview.rgba, width: preview.width, height: preview.height, preset: .png)
            return .reference(verified, png, preview.width, preview.height)
        }
        return .source(verified, preview)
    }
}

// Avoid stacking large decodes when a cancelled file is still in ImageIO.
actor MediaIntake {
    func run(_ request: StillIntake) throws -> StillIntake.Result { try request.prepare() }
}

extension Studio {
    func pickStill(asReference: Bool = false, appendReference: Bool = false) {
        let owner = project
        guard !isImporting, !asReference || owner != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = StillMedia.importTypes
        panel.allowsMultipleSelection = !asReference
        panel.message = asReference ? "Choose a photo with the look you want."
            : "Choose one or more photos to grade. They share this project's reference."
        panel.chooseWorkspaceURLs { [weak self] urls in
            guard let self, self.project?.id == owner?.id, let first = urls.first else { return }
            if asReference || urls.count == 1 {
                self.startStillImport(first, asReference: asReference, appendReference: appendReference)
            } else {
                self.importStills(urls)
            }
        }
    }

    /// Imports several photos one after another into the current project, which keeps its references.
    /// The first one opens. The rest arrive in the media list, so you can start on a photo at once, and opening
    /// another one doesn't stop them. Files that fail are named at the end, and photos that need a colour profile
    /// are asked about together.
    func importStills(_ urls: [URL], note: String? = nil) {
        runImport(urls.map { ($0, nil) }, declareSRGB: false, note: note)
    }

    private func runImport(_ files: [(url: URL, digest: String?)], declareSRGB: Bool, note: String?) {
        cancelImport()
        let run = ImportRun(total: files.count)
        importRun = run
        Task { [weak self] in
            var imported = 0, missing = files.map(\.url.lastPathComponent)
            var home = self?.project
            var failed: [(name: String, reason: String)] = []
            var unnamed: [StillProfileRequest] = []
            for (index, file) in files.enumerated() {
                guard let self, self.importRun?.id == run.id else { break }
                self.importRun?.current = index + 1
                guard let (task, result) = self.beginStillImport(file.url, declareSRGB: declareSRGB, expectedDigest: file.digest,
                                                                 opens: imported == 0) else { break }
                await task.value
                switch result.outcome {
                case .imported(let project):
                    imported += 1
                    missing[index] = ""
                    home = project
                case .failed(let reason): failed.append((file.url.lastPathComponent, reason))
                case .needsProfile(let request): unnamed.append(request)
                case .stopped: break
                }
            }
            guard let self else { return }
            let stopped = self.importRun?.id != run.id
            if !stopped { self.importRun = nil }
            let count = "\(imported) of \(files.count) photos"
            let left = home.flatMap { $0.id != self.project?.id ? $0.name : nil }
            self.status = stopped ? "Import stopped. Added \(count)\(left.map { " to “\($0)”" } ?? "")." : "Imported \(count)"
            var problems: [String] = []
            missing.removeAll { $0.isEmpty }
            if stopped, let left, !missing.isEmpty {
                // Cancel is a choice. Opening another project may not have been meant to stop anything.
                let names = missing.prefix(50).joined(separator: ", ") + (missing.count > 50 ? " and \(missing.count - 50) more" : "")
                problems.append("Opening another project stopped the import. \(count) are in “\(left)”. Not added: \(names).")
            }
            if failed.count == 1 {
                problems.append("Couldn't import \(failed[0].name). \(failed[0].reason)")
            } else if !failed.isEmpty {
                problems.append("Couldn't import \(failed.count) photos.\n" + failed.map { "\($0.name): \($0.reason)" }.joined(separator: "\n"))
            }
            // Files that were never tried, such as a video dropped with photos, are named last.
            if let note { problems.append(note) }
            let problem = problems.isEmpty ? nil : problems.joined(separator: "\n\n")
            if !stopped, var request = unnamed.first {
                request.more = Array(unnamed.dropFirst())
                // The first photo that arrived may have created the project.
                request.project = self.project
                request.note = problem
                self.profileRequest = request
            } else if let problem {
                self.error = problem
            }
        }
    }

    func confirmSRGB() {
        guard let request = profileRequest else { return }
        profileRequest = nil
        guard request.reference ? request.project == project : request.project?.id == project?.id else {
            error = "The project changed. Choose the photo again."
            return
        }
        if request.more.isEmpty, request.note == nil {
            startStillImport(request.url, asReference: request.reference, declareSRGB: true,
                             appendReference: request.appendReference, expectedDigest: request.digest)
        } else {
            runImport(([request] + request.more).map { ($0.url, $0.digest) }, declareSRGB: true, note: request.note)
        }
    }

    /// Leaves out the photos without a profile, and still says what else went wrong.
    func declineProfile() {
        let note = profileRequest?.note
        profileRequest = nil
        if let note { error = note }
    }

    /// Stops the photo being read and every photo after it.
    func cancelImport() {
        importGeneration = UUID()
        importing?.cancel()
        importing = nil
        importRun = nil
        profileRequest = nil
    }

    /// `copyIntoLibrary` keeps a copy of the original in the library instead of a link to it, for files
    /// whose location can disappear, such as the sample inside the app, which every update replaces.
    @discardableResult
    func startStillImport(_ url: URL, asReference: Bool = false, declareSRGB: Bool = false,
                          appendReference: Bool = false, expectedDigest: String? = nil,
                          development: Data? = nil, copyIntoLibrary: Bool = false) -> Task<Void, Never>? {
        cancelImport()
        guard let (task, _) = beginStillImport(url, asReference: asReference, declareSRGB: declareSRGB,
            appendReference: appendReference, expectedDigest: expectedDigest, development: development,
            copyIntoLibrary: copyIntoLibrary, report: true) else { return nil }
        return task
    }

    /// Reads one file and adds it to the project that was open when it started.
    private func beginStillImport(_ url: URL, asReference: Bool = false, declareSRGB: Bool = false,
                                  appendReference: Bool = false, expectedDigest: String? = nil,
                                  development: Data? = nil, copyIntoLibrary: Bool = false, opens: Bool = true,
                                  report: Bool = false) -> (Task<Void, Never>, StillImportResult)? {
        guard let coordinator else { return nil }
        let assumeSRGB = UserDefaults.standard.bool(forKey: Preference.assumeSRGB)
        let request = StillIntake(url: url, library: SourceLibrary(coordinator),
                                  managed: copyIntoLibrary || url.deletingLastPathComponent() == root,
                                  asReference: asReference, appendReference: appendReference,
                                  declareSRGB: declareSRGB || assumeSRGB,
                                  expectedDigest: expectedDigest, project: project, clipID: clip?.id, development: development)
        let generation = importGeneration
        let result = StillImportResult()
        let work = Task { [weak self, mediaIntake] in
            defer { if self?.importGeneration == generation { self?.importing = nil } }
            do {
                let read = try await mediaIntake.run(request)
                // A new photo moves the project on, which would throw away a match or an export being worked out.
                while let self, self.isBusy || self.nativeExport != nil { try await Task.sleep(for: .milliseconds(100)) }
                try Task.checkCancellation()
                guard let self else { return }
                result.outcome = try self.accept(read, request: request, opens: opens)
                if report, case .needsProfile(let question) = result.outcome { self.profileRequest = question }
            } catch {
                guard !Task.isCancelled else { return }
                result.outcome = .failed(error.localizedDescription)
                if report { self?.error = error.localizedDescription }
            }
        }
        importing = work
        return (work, result)
    }

    // Command-line verification needs a synchronous setup before inspecting the viewer.
    func importStill(_ url: URL, asReference: Bool = false, declareSRGB: Bool = false,
                     expectedReferenceProject: ProjectRecord? = nil, appendReference: Bool = false) {
        guard let coordinator else { return }
        let request = StillIntake(url: url, library: SourceLibrary(coordinator),
                                  managed: url.deletingLastPathComponent() == root,
                                  asReference: asReference, appendReference: appendReference, declareSRGB: declareSRGB,
                                  expectedDigest: nil, project: expectedReferenceProject ?? project, clipID: clip?.id)
        do {
            if case .needsProfile(let question) = try accept(request.prepare(), request: request, reusePreview: false) {
                profileRequest = question
            }
        } catch { self.error = error.localizedDescription }
    }

    /// The photo belongs to the project it was chosen for. Opening another photo there in the meantime is fine.
    private func accept(_ result: StillIntake.Result, request: StillIntake, reusePreview: Bool = true,
                        opens: Bool = true) throws -> StillImportOutcome {
        // A reference that was slow to load must not replace one chosen since, so nothing at all may have changed.
        guard let coordinator, request.asReference ? project == request.project : project?.id == request.project?.id else {
            throw ContractError.invalid("The project changed. Choose the photo again.")
        }
        if case .profile(let confirmation) = result { return .needsProfile(confirmation) }
        let stays = clip?.id != request.clipID
        if project == nil {
            // Opening the new project stops any import in progress, which is this one.
            let run = importRun
            importing = nil
            importRun = nil
            createProject(request.url.deletingPathExtension().lastPathComponent)
            importRun = run
        }
        guard let project else { throw ContractError.invalid(error ?? "The project couldn't be created.") }
        switch result {
        case .profile: break
        case .reference(let verified, let png, let width, let height):
            guard !request.appendReference || selectedReferences.count < 3 else {
                throw ContractError.invalid("Remove a reference before adding another.")
            }
            let selection = ReferenceInput(sourceAssetID: verified.asset.id, imagePNG: png,
                                           width: width, height: height,
                                           facets: facets.map(\.rawValue).sorted(), strength: strength)
            _ = try coordinator.importReference(projectID: project.id, expectedRevision: project.revision, prepared: verified)
            try saveReferenceSelection([selection], appending: request.appendReference, project: project, state: coordinator)
            try refreshSavedReference()
            status = "Reference selected"
        case .source(let verified, let pixels):
            let input = verified.asset
            let identity = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
            _ = try coordinator.importStill(projectID: project.id, expectedRevision: project.revision,
                                            prepared: verified, recipe: identity)
            if opens, !stays {
                try refreshProject(choose: input.clipID, prepared: reusePreview ? pixels : nil)
            } else {
                try refreshMedia()
            }
            status = "Imported \(request.url.lastPathComponent)"
        }
        return .imported(project)
    }
}
