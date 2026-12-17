import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
@testable import ThemeGrade
@testable import ThemeGradePersistence

/// A small library that tests can fill with every kind of thing, and compare before and after something is deleted (N23).
final class LibraryWorld {
    let root: URL, library: URL, originals: URL
    private(set) var state: ProjectCoordinator
    let theme: ThemeRecord
    private let renderer: ColorRenderer
    private var luts: [String: CubeLUT] = [:]
    static let width = 8, height = 6

    init(faults: ((PersistenceCheckpoint) throws -> Void)? = nil) throws {
        root = FileManager.default.temporaryDirectory.appending(path: "World-" + UUID().uuidString)
        library = root.appending(path: "Library")
        originals = root.appending(path: "Originals")
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        state = try ProjectCoordinator(root: library, faultInjector: faults)
        renderer = try ColorRenderer(backend: .cpu)
        theme = try state.createTheme(name: "Dusk")
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func reopen() throws { state = try ProjectCoordinator(root: library) }

    func revision(_ project: UUID) throws -> Int64 { try state.project(id: project).revision }

    @discardableResult
    func addProject(_ name: String, theme: UUID? = nil) throws -> UUID {
        try state.createProject(name: name, themeID: theme ?? self.theme.id).id
    }

    static func pixels(_ seed: Int) -> [Float] {
        (0..<width * height).flatMap { index -> [Float] in
            let colour = [index * 37 + seed * 11, index * 53 + seed * 29, index * 97 + seed * 7]
            return colour.map { Float($0 % 256) / 255 } + [1]
        }
    }

    func picture(_ seed: Int, name: String? = nil) throws -> URL {
        let url = originals.appending(path: name ?? "Photo \(seed).png")
        if !FileManager.default.fileExists(atPath: url.path) {
            try StillMedia.encode(Self.pixels(seed), width: Self.width, height: Self.height, preset: .png).write(to: url)
        }
        return url
    }

    /// Adds a photo, either copied into the library or linked where it is.
    @discardableResult
    func addPhoto(_ project: UUID, seed: Int, copied: Bool = false) throws -> UUID {
        let input = StillAssetInput(url: try picture(seed), width: Self.width, height: Self.height, profile: .sRGB, managed: copied)
        let recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .sRGB)
        _ = try state.importStill(projectID: project, expectedRevision: revision(project), asset: input, recipe: recipe)
        return input.clipID
    }

    @discardableResult
    func edit(_ clipID: UUID, label: String = "By hand", _ change: (inout RecipeV1) throws -> Void) throws -> UUID {
        let clip = try state.clip(id: clipID)
        var recipe = try state.recipe(gradeID: clip.workingGradeID)
        try change(&recipe)
        _ = try state.commitManualGrade(projectID: clip.projectID, expectedRevision: revision(clip.projectID), clipID: clipID,
                                        baseGradeID: clip.workingGradeID, recipe: recipe, label: label)
        return try state.clip(id: clipID).workingGradeID
    }

    func storeLUT(_ strength: Double) throws -> LUTReference {
        var text = "LUT_3D_SIZE 17\n"
        for b in 0..<17 { for g in 0..<17 { for r in 0..<17 {
            let values = [r, g, b].enumerated().map { pow(Double($0.element) / 16, 1 + strength * Double($0.offset + 1) / 10) }
            text += values.map { String(format: "%.6f", $0) }.joined(separator: " ") + "\n"
        } } }
        let cube = try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
        let vertices = try state.putArtifact(cube.canonicalVertices, mediaType: "application/octet-stream", role: "lut_vertices")
        let digest = try state.putArtifact(cube.manifest, mediaType: "application/json", role: "lut", dependencies: [vertices])
        luts[digest] = cube
        return try cube.reference(strength: 0.8)
    }

    @discardableResult
    func addArea(_ clipID: UUID, from edge: Double = 0.6, exposure: Double = -0.5) throws -> UUID {
        let clip = try state.clip(id: clipID)
        let area = PhotoArea(kind: .line, start: MaskPoint(x: 0.5, y: 0), end: MaskPoint(x: 0.5, y: edge))
        let saved = try state.savePhotoArea(projectID: clip.projectID, expectedRevision: revision(clip.projectID), clipID: clipID, label: "Sky",
                                            area: area, plane: area.plane(size: MaskRasterSize(width: Self.width, height: Self.height)))
        return try edit(clipID, label: "Area") {
            $0.localLayers.append(try LocalLayerV1(id: UUIDv7.make(), maskTrackID: saved.maskTrackID, maskRevisionDigest: saved.maskRevisionDigest,
                                                   sourceRange: saved.sourceRange, opacity: 1, ops: OpsV1(exposureEV: exposure)))
        }
    }

    /// Protects the colours in an area as they are now.
    func protect(_ clipID: UUID) throws {
        let clip = try state.clip(id: clipID)
        let area = PhotoArea(kind: .oval, start: MaskPoint(x: 0.5, y: 0.5), end: MaskPoint(x: 0.9, y: 0.9))
        let saved = try state.savePhotoArea(projectID: clip.projectID, expectedRevision: revision(clip.projectID), clipID: clipID, label: "Face",
                                            area: area, plane: area.plane(size: MaskRasterSize(width: Self.width, height: Self.height)))
        _ = try state.pinAppearance(projectID: clip.projectID, expectedRevision: revision(clip.projectID), clipID: clipID,
                                    baseGradeID: clip.workingGradeID, maskTrackID: saved.maskTrackID,
                                    maskRevisionDigest: saved.maskRevisionDigest, sourceRange: saved.sourceRange)
    }

    func unprotect(_ clipID: UUID) throws {
        let clip = try state.clip(id: clipID)
        let locks = try state.recipe(gradeID: clip.workingGradeID).appearanceLocks
        _ = try state.unlockAppearance(projectID: clip.projectID, expectedRevision: revision(clip.projectID), clipID: clipID,
                                       baseGradeID: clip.workingGradeID, lockIDs: locks.map(\.id))
    }

    /// Offers three previews and keeps one of them, or none.
    @discardableResult
    func tryPreviews(_ clipID: UUID, keep index: Int?) throws -> [UUID] {
        let clip = try state.clip(id: clipID), base = try state.recipe(gradeID: clip.workingGradeID)
        let candidates = [0.1, 0.2, 0.3].map { amount in
            var recipe = base
            recipe.globalOps.warmth = amount
            return ProposedGrade(recipe: recipe, label: "Match \(amount)")
        }
        let receipt = try state.materializeCandidates(projectID: clip.projectID, expectedRevision: revision(clip.projectID), clipID: clipID,
                                                      baseGradeID: clip.workingGradeID, candidates: candidates)
        let grades = candidates.compactMap { receipt.candidateGrades[$0.id] }
        if let index {
            _ = try state.applyCandidate(projectID: clip.projectID, expectedRevision: revision(clip.projectID), clipID: clipID,
                                         baseGradeID: clip.workingGradeID, gradeID: grades[index])
        }
        return grades
    }

    /// Teaches the project's theme from the current version. Returns the example's approval.
    @discardableResult
    func teach(_ clipID: UUID) throws -> UUID {
        let clip = try state.clip(id: clipID), project = try state.project(id: clip.projectID)
        func preview(_ rgba: [Float]) throws -> Data { try StillMedia.encode(rgba, width: Self.width, height: Self.height, preset: .png) }
        let seed = Int(clipID.uuid.15)
        _ = try state.rememberGrade(projectID: clip.projectID, expectedRevision: project.revision, clipID: clipID, gradeID: clip.workingGradeID,
                                    sourcePreview: preview(Self.pixels(1000 + seed)), resultPreview: preview(Self.pixels(2000 + seed)),
                                    descriptor: Data(#"{"extractor_version":"tg-source-descriptor-1","source_mean_luminance_class":"dark","seed":\#(seed)}"#.utf8))
        let version = try state.theme(id: project.themeID).currentVersionID
        return try state.themeEvidence(themeID: project.themeID, versionID: version).last { $0.kind == "grade_approved" && $0.gradeID == clip.workingGradeID }!.id
    }

    func withdraw(_ lesson: UUID, theme id: UUID? = nil) throws {
        let theme = try state.theme(id: id ?? theme.id)
        _ = try state.revokeFeedback(themeID: theme.id, expectedVersionID: theme.currentVersionID, feedbackID: lesson, reason: "Not any more")
    }

    @discardableResult
    func saveStyle(_ name: String, strength: Double) throws -> StyleRecord {
        let lut = try storeLUT(strength)
        let thumbnail = try state.putArtifact(Data("picture \(name)".utf8), mediaType: "image/jpeg", role: "style_thumbnail")
        return try state.saveStyle(name: name, lutSHA256: lut.sha256, thumbnailSHA256: thumbnail,
                                   details: .init(origin: "grade", start: [], startVersion: ""))
    }

    /// Adds reference photos and makes them the project's choice.
    func chooseReferences(_ project: UUID, seeds: [Int]) throws {
        let chosen = try seeds.map { seed in
            let input = StillAssetInput(url: try picture(seed), width: Self.width, height: Self.height, profile: .sRGB, managed: true)
            _ = try state.importReference(projectID: project, expectedRevision: revision(project), asset: input)
            return ReferenceInput(sourceAssetID: input.id, imagePNG: try Data(contentsOf: input.url), width: Self.width, height: Self.height)
        }
        _ = try state.setReferenceSelection(projectID: project, expectedRevision: revision(project), references: chosen)
    }

    /// Records an export of the photo as the app does, and finishes or fails it.
    func recordTask(_ clipID: UUID) throws {
        let clip = try state.clip(id: clipID)
        let input = Data(#"{"clip_instance_id":"\#(clipID.uuidString.lowercased())","grade_version_id":"\#(clip.workingGradeID.uuidString.lowercased())"}"#.utf8)
        let ticket = try state.beginJob(projectID: clip.projectID, expectedRevision: revision(clip.projectID), method: "quality.evaluate", input: input)
        _ = try state.finishJob(ticket, output: Data("report \(clipID)".utf8))
    }

    // MARK: Looking at the library

    /// The exact bytes that a saved version gives for its photo.
    func rendered(_ gradeID: UUID, from state: ProjectCoordinator? = nil) throws -> Data {
        let state = state ?? self.state
        let recipe = try state.recipe(gradeID: gradeID)
        let source = try Studio.SourceLibrary(state).readStill(state.asset(id: recipe.sourceAssetID))
        let lut = try recipe.globalLUT.map { reference in
            if let known = luts[reference.sha256] {
                // The file itself still has to be there and whole.
                _ = try state.verifyLUT(recipe)
                return known
            }
            let manifest = try state.artifact(digest: reference.sha256)
            let vertices = try JSONDecoder().decode(WireValue.self, from: manifest).objectValue?["vertex_blob_sha256"]?.stringValue ?? ""
            return try CubeLUT.load(manifest: manifest, vertices: state.artifact(digest: vertices))
        }
        let plan = try recipe.hasSpatialEdits ? StillGradeFramePlan.load(recipe: recipe, gradeID: gradeID, state: state) : nil
        let rgba = try StillGradeFramePlan.render(source, recipe: recipe, lut: lut, renderer: renderer, plan: plan).rgba
        return rgba.withUnsafeBytes { Data($0) }
    }

    struct Contents: Equatable {
        var photos: [UUID: UUID] = [:]
        var versions: [UUID: Data] = [:]
        var examples: Set<UUID> = []
        var styles: Set<UUID> = []
        var references: [UUID: [String]] = [:]
    }

    /// Everything a person can see, with each version rendered.
    func contents(of state: ProjectCoordinator? = nil) throws -> Contents {
        let state = state ?? self.state
        var found = Contents()
        for project in try state.projects() {
            found.references[project.id] = try state.referenceSelection(projectID: project.id).map { reference in
                _ = try state.artifact(digest: reference.imageDigest)
                return try ContentDigest.sha256(state.sourceData(assetID: reference.sourceAssetID))
            }
            for clip in try state.clips(projectID: project.id) {
                found.photos[clip.id] = clip.workingGradeID
                for grade in try state.grades(clipID: clip.id) { found.versions[grade.id] = try rendered(grade.id, from: state) }
            }
        }
        for theme in try state.themes(includeArchived: true) {
            for example in try state.approvedExamples(themeID: theme.id, versionID: theme.currentVersionID) {
                for digest in [example.sourcePreviewDigest, example.resultPreviewDigest, example.descriptorDigest] { _ = try state.artifact(digest: digest) }
                _ = try state.recipe(gradeID: example.gradeID)
                found.examples.insert(example.id)
            }
        }
        for style in try state.styles() {
            _ = try state.artifact(digest: style.lutSHA256)
            _ = try state.artifact(digest: style.thumbnailSHA256)
            found.styles.insert(style.id)
        }
        return found
    }

    /// The bytes of every file in the library.
    func size() throws -> Int64 {
        try files().reduce(0) { $0 + Int64(try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    }

    func files() throws -> [URL] {
        let found = FileManager.default.enumerator(at: library, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
        return try (found?.allObjects as? [URL] ?? []).filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
    }

    /// Files on the disk and files the database knows have to be the same ones.
    func filesMatchRecords() throws -> Bool {
        let stored = Set(try files().map(\.lastPathComponent).filter(ContentStore.isDigest))
        let known = Set(try state.db.query("SELECT sha256 FROM blob_records").map { try $0.text("sha256") })
        return stored == known
    }

    /// The contents and dates of the person's own files.
    func originalFacts() throws -> [String: String] {
        var facts: [String: String] = [:]
        for url in try FileManager.default.contentsOfDirectory(at: originals, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            facts[url.lastPathComponent] = "\(ContentDigest.sha256(try Data(contentsOf: url))) \(date?.timeIntervalSince1970 ?? 0)"
        }
        return facts
    }
}
