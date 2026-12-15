import AppKit
import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import UniformTypeIdentifiers

struct ImportedPixels: Sendable {
    let photo: StillImage
    let preview: StillImage
}

struct StillProfileRequest: Sendable {
    let url: URL
    let reference: Bool
    let appendReference: Bool
    let project: ProjectRecord?
    let clipID: UUID?
    let digest: String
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
        case source(PreparedStillImport, ImportedPixels)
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
        let photo: StillImage
        let verified: PreparedStillImport
        let converted: (photo: StillImage, input: String, treatment: String)?
        do {
            converted = development == nil ? try StillMedia.phoneRendition(data, declareSRGB: declareSRGB) : nil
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
            photo = try StillMedia.open(bytes)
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
        } else {
            do {
                photo = try NativeCapabilities.openStillForImport(data, declareSRGB: declareSRGB)
            } catch StillMediaError.needsProfile {
                return .profile(StillProfileRequest(url: url, reference: asReference, appendReference: appendReference,
                    project: project, clipID: clipID, digest: ContentDigest.sha256(data)))
            }
            var input = StillAssetInput(url: url, width: photo.width, height: photo.height, profile: .sRGB,
                                       orientation: photo.orientation, managed: managed,
                                       declaredProfile: photo.profileWasDeclared, expectedSourceDigest: photo.sourceDigest)
            input.development = development
            verified = try library.prepare(input)
        }
        try Task.checkCancellation()
        let preview = try photo.preview(checkCancellation: Task.checkCancellation)
        if asReference {
            let png = try StillMedia.encode(preview.rgba, width: preview.width, height: preview.height, preset: .png)
            return .reference(verified, png, preview.width, preview.height)
        }
        return .source(verified, ImportedPixels(photo: photo, preview: preview))
    }
}

// Avoid stacking large decodes when a cancelled file is still in ImageIO.
actor MediaIntake {
    func run(_ request: StillIntake) throws -> StillIntake.Result { try request.prepare() }
}

extension Studio {
    func pickStill(asReference: Bool = false, appendReference: Bool = false) {
        let owner = project
        let selected = clip?.id
        guard importing == nil, !asReference || owner != nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = StillMedia.importTypes
        panel.allowsMultipleSelection = !asReference
        panel.message = asReference ? "Choose a photo with the look you want."
            : "Choose one or more photos to grade. They share this project's reference."
        panel.chooseWorkspaceURLs { [weak self] urls in
            guard let self, self.project == owner, self.clip?.id == selected, let first = urls.first else { return }
            if asReference || urls.count == 1 {
                self.startStillImport(first, asReference: asReference, appendReference: appendReference)
            } else {
                self.importStills(urls)
            }
        }
    }

    /// Imports several photos one after another into the current project, which keeps its references.
    /// A file that fails is skipped and named at the end. A photo that needs a colour-profile choice
    /// stops the run, so that question is never lost.
    func importStills(_ urls: [URL], note: String? = nil) {
        Task { [weak self] in
            var imported = 0
            var failed: [String] = []
            for (index, url) in urls.enumerated() {
                guard let self else { return }
                self.error = nil
                guard let task = self.startStillImport(url) else { return }
                await task.value
                if self.profileRequest != nil {
                    let left = urls.count - index - 1
                    if left > 0 {
                        self.status = "Choose a colour profile for \(url.lastPathComponent), then import the other \(left) again."
                    }
                    return
                }
                if self.error != nil { failed.append(url.lastPathComponent) } else { imported += 1 }
            }
            guard let self else { return }
            self.status = "Imported \(imported) of \(urls.count) photos"
            if !failed.isEmpty {
                self.error = "Couldn't import \(failed.joined(separator: ", ")). \(self.error ?? "")"
            }
            // Files that were never tried, such as a video dropped with photos, are named last.
            if let note { self.error = [self.error, note].compactMap { $0 }.joined(separator: " ") }
        }
    }

    func confirmSRGB() {
        guard let request = profileRequest else { return }
        profileRequest = nil
        guard request.project == project, request.clipID == clip?.id else {
            error = "The project changed. Choose the photo again."
            return
        }
        startStillImport(request.url, asReference: request.reference, declareSRGB: true,
                         appendReference: request.appendReference, expectedDigest: request.digest)
    }

    func cancelImport() {
        importGeneration = UUID()
        importing?.cancel()
        importing = nil
        profileRequest = nil
    }

    @discardableResult
    /// `copyIntoLibrary` keeps a copy of the original in the library instead of a link to it, for files
    /// whose location can disappear, such as the sample inside the app, which every update replaces.
    func startStillImport(_ url: URL, asReference: Bool = false, declareSRGB: Bool = false,
                          appendReference: Bool = false, expectedDigest: String? = nil,
                          development: Data? = nil, copyIntoLibrary: Bool = false) -> Task<Void, Never>? {
        guard let coordinator else { return nil }
        cancelImport()
        let assumeSRGB = UserDefaults.standard.bool(forKey: Preference.assumeSRGB)
        let request = StillIntake(url: url, library: SourceLibrary(coordinator),
                                  managed: copyIntoLibrary || url.deletingLastPathComponent() == root,
                                  asReference: asReference, appendReference: appendReference,
                                  declareSRGB: declareSRGB || assumeSRGB,
                                  expectedDigest: expectedDigest, project: project, clipID: clip?.id, development: development)
        let generation = importGeneration
        let work = Task { [weak self, mediaIntake] in
            defer { if self?.importGeneration == generation { self?.importing = nil } }
            do {
                let result = try await mediaIntake.run(request)
                try Task.checkCancellation()
                try self?.accept(result, request: request)
            } catch {
                if !Task.isCancelled { self?.error = error.localizedDescription }
            }
        }
        importing = work
        return work
    }

    // Command-line verification needs a synchronous setup before inspecting the viewer.
    func importStill(_ url: URL, asReference: Bool = false, declareSRGB: Bool = false,
                     expectedReferenceProject: ProjectRecord? = nil, appendReference: Bool = false) {
        guard let coordinator else { return }
        let request = StillIntake(url: url, library: SourceLibrary(coordinator),
                                  managed: url.deletingLastPathComponent() == root,
                                  asReference: asReference, appendReference: appendReference, declareSRGB: declareSRGB,
                                  expectedDigest: nil, project: expectedReferenceProject ?? project, clipID: clip?.id)
        do { try accept(request.prepare(), request: request, reusePreview: false) }
        catch { self.error = error.localizedDescription }
    }

    private func accept(_ result: StillIntake.Result, request: StillIntake, reusePreview: Bool = true) throws {
        guard let coordinator, project == request.project, clip?.id == request.clipID else {
            throw ContractError.invalid("The project changed. Choose the photo again.")
        }
        if case .profile(let confirmation) = result { profileRequest = confirmation; return }
        importing = nil
        if project == nil { createProject(request.url.deletingPathExtension().lastPathComponent) }
        guard let project else { return }
        switch result {
        case .profile: return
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
            try refreshProject(choose: input.clipID, prepared: reusePreview ? pixels : nil)
            status = "Imported \(request.url.lastPathComponent)"
        }
    }
}
