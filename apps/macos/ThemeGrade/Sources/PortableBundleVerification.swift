#if THEMEGRADE_VERIFICATION
import Darwin
import Foundation
import ImageIO
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence

@MainActor
enum PortableBundleVerification {
    private struct Original: Codable {
        let id: UUID
        let name: String
        let digest: String
        let byteLength: Int64
    }

    private struct ReferenceSample: Codable, Equatable {
        let id: UUID
        let index: Int
        let time: RationalTime
        let imageDigest: String
        let frameIndexDigest: String
        let width: Int
        let height: Int
        let facets: [String]
        let strength: Double
    }

    private struct Replay: Codable {
        let projectID: UUID
        let clipID: UUID
        let gradeID: UUID
        let gradeDigest: String
        let baselineDigest: String
        let lutDigest: String
        let maskDigests: [String]
        let originals: [Original]
        let references: [ReferenceSample]
        let renderDigest: String
        let exportDigest: String
    }

    static func run() -> Never {
        Task {
            do {
                let arguments = ProcessInfo.processInfo.arguments
                guard arguments.count >= 4 else {
                    throw ContractError.invalid("Supply prepare or replay and the transfer folder.")
                }
                _ = try await NativeCapabilities.current()
                let folder = URL(fileURLWithPath: arguments[3], isDirectory: true)
                switch (arguments[2], arguments.count) {
                case ("prepare", 5):
                    try await prepare(in: folder, videoReference: URL(fileURLWithPath: arguments[4]))
                case ("replay", 4):
                    try await replay(in: folder)
                default:
                    throw ContractError.invalid("Prepare requires a reference video. Replay requires only the relocated transfer folder.")
                }
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Portable bundle verification failed: \(error.localizedDescription)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Portable bundle verification run loop exited.")
    }

    private static func prepare(in folder: URL, videoReference: URL) async throws {
        let files = FileManager.default
        guard try files.contentsOfDirectory(atPath: folder.path).isEmpty else {
            throw ContractError.invalid("Use an empty folder for the sender.")
        }
        let size = try VideoMedia.sourceIdentity(videoReference).length
        guard size <= 32 * 1024 * 1024 else {
            throw ContractError.invalid("Use a verification reference of at most 32 MiB.")
        }
        let originals = folder.appending(path: "Originals")
        try files.createDirectory(at: originals, withIntermediateDirectories: false)
        let photo = originals.appending(path: "Source.png")
        let movie = originals.appending(path: "Reference").appendingPathExtension(videoReference.pathExtension)
        try makePhoto().write(to: photo, options: .withoutOverwriting)
        try files.copyItem(at: videoReference, to: movie)
        let studio = Studio(root: folder.appending(path: "Author Library")) { try ColorRenderer(backend: .cpu) }
        studio.importStill(photo)
        guard let state = studio.coordinator, let start = studio.recipe, let renderer = studio.renderer else {
            throw ContractError.invalid(studio.error ?? "Could not create the authoring library.")
        }
        var withLUT = start
        let cube = try makeLUT()
        let vertices = try state.putArtifact(cube.canonicalVertices, mediaType: "application/octet-stream", role: "lut_vertices")
        let lut = try state.putArtifact(cube.manifest, mediaType: "application/json", role: "lut", dependencies: [vertices])
        withLUT.globalLUT = LUTReference(sha256: lut, size: cube.size, strength: 0.65)
        studio.commit(withLUT, label: "Verified imported LUT")
        try studio.protectStillRegion(StillReferenceRectangle(62_500, 125_000, 312_500, 875_000))
        studio.edit { $0.exposureEV = -0.5 }
        studio.commitDraft(label: "Darken outside protection")
        try addStaticLayer(studio)
        studio.approveWorking()
        guard let project = studio.project, let clip = studio.clip, let recipe = studio.recipe, studio.error == nil,
              recipe.globalLUT?.sha256 == lut, recipe.appearanceLocks.count == 1, recipe.localLayers.count == 1,
              clip.acceptedGradeID == clip.workingGradeID, let lock = recipe.appearanceLocks.first else {
            throw ContractError.invalid(studio.error ?? "The authoring grade did not retain its spatial and LUT dependencies.")
        }

        let reference = try await NativeCapabilities.inspectVideoForImport(movie)
        let indices = try VideoReferenceCapture.representativeSamples(in: reference.frameIndex, from: 0,
                                                                       through: reference.frameIndex.samples.count - 1)
        guard indices.count == 3, let primary = indices.last else {
            throw ContractError.invalid("The verification movie needs at least three indexed presentation frames.")
        }
        let capture = try await VideoReferenceCapture.prepare(source: reference, indices: indices, renderer: renderer)
        _ = try capture.publish(in: state, project: project, primary: primary, facets: ["contrast", "palette"], strength: 0.75)
        try studio.refreshSavedReference()
        guard studio.primaryReference?.sampleIndex == primary, let referenceID = studio.primaryReference?.sourceAssetID else {
            throw ContractError.invalid("The authoring library did not retain the chosen primary reference.")
        }
        let references = try referenceSamples(in: state, projectID: project.id)
        let inputs = try [clip.sourceAssetID, referenceID].map { id in
            let asset = try state.asset(id: id)
            return Original(id: id, name: asset.name, digest: asset.sha256, byteLength: asset.byteLength)
        }
        let expectation = Replay(projectID: project.id, clipID: clip.id, gradeID: clip.workingGradeID,
            gradeDigest: try state.grade(id: clip.workingGradeID).recipeDigest, baselineDigest: lock.baselineRecipeDigest,
            lutDigest: lut, maskDigests: [lock.maskRevisionDigest, recipe.localLayers[0].maskRevisionDigest],
            originals: inputs, references: references, renderDigest: try renderDigest(studio),
            exportDigest: try await export(studio, to: folder.appending(path: "Author.png")))
        try state.verifyIntegrity()
        for (name, policy) in [("Included", BundleMediaPolicy.includeSources), ("Linked", .linked)] {
            _ = try state.exportProjectBundle(projectID: project.id, to: folder.appending(path: name + ".themegrade"),
                                              mediaPolicy: policy)
        }
        try CanonicalJSON.encode(expectation).write(to: folder.appending(path: "expectation.json"), options: .withoutOverwriting)
        print("Prepared included and linked bundles with one LUT, two reviewed still masks and three indexed video reference samples.")
    }

    private static func addStaticLayer(_ studio: Studio) throws {
        guard let state = studio.coordinator, let project = studio.project, let clip = studio.clip,
              let recipe = studio.recipe, let asset = studio.asset else {
            throw ContractError.invalid("The authoring still is unavailable.")
        }
        let frame = try state.stillMaskFrame(clipID: clip.id)
        let range = try state.clipSourceRange(clipID: clip.id)
        let box = ManualMaskEdit(operation: .add,
            shape: .box(from: MaskPoint(x: 0.65, y: 0.15), to: MaskPoint(x: 0.94, y: 0.85)))
        let capture = try state.saveManualMask(projectID: project.id, expectedRevision: project.revision,
            frame: frame, label: "Warm details", edits: [box],
            viewport: MaskViewRect(x: 0, y: 0, width: Double(asset.width), height: Double(asset.height)))
        guard let region = capture.regionID, let revision = capture.afterRevision,
              let pending = try state.manualMasks(projectID: project.id, frame: frame).first(where: { $0.id == region }) else {
            throw ContractError.invalid("Could not save the portable layer mask.")
        }
        _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: revision, frame: frame,
            regionID: region, priorManifestDigest: pending.manifestDigest, sourceRange: range)
        guard let approved = try state.manualMasks(projectID: project.id, frame: frame).first(where: { $0.id == region }),
              approved.reviewState == .approved else {
            throw ContractError.invalid("Could not approve the portable layer mask.")
        }
        let bundle = try MaskBundle.decode(state.artifact(digest: approved.manifestDigest))
        var next = recipe
        next.localLayers.append(LocalLayerV1(id: UUIDv7.make(), maskTrackID: bundle.maskTrackID,
            maskRevisionDigest: approved.manifestDigest, sourceRange: range, opacity: 0.8, ops: OpsV1(warmth: 0.2)))
        try studio.refreshProject(choose: clip.id)
        studio.commit(next, label: "Warm the selected details")
    }

    private static func replay(in folder: URL) async throws {
        let files = FileManager.default
        guard !files.fileExists(atPath: folder.appending(path: "Author Library").path) else {
            throw ContractError.invalid("Replay requires a fresh location without the authoring library.")
        }
        let expectation = try CanonicalJSON.decode(Replay.self, from: Data(contentsOf: folder.appending(path: "expectation.json")))
        for (name, linked) in [("Included", false), ("Linked", true)] {
            let library = folder.appending(path: "\(name) Recipient Library")
            guard !files.fileExists(atPath: library.path) else { throw ContractError.invalid("Use a fresh recipient library.") }
            let state = try ProjectCoordinator(root: library)
            let imported = try state.importBundle(from: folder.appending(path: "\(name).themegrade"))
            let expectedLinks = linked ? Set(expectation.originals.map(\.id)) : []
            guard imported.projectID == expectation.projectID, Set(imported.linkedAssetIDs) == expectedLinks,
                  try referenceSamples(in: state, projectID: expectation.projectID) == expectation.references else {
                throw ContractError.invalid("The recipient did not retain the exact selected reference derivatives.")
            }
            for original in expectation.originals {
                if linked { try relink(original, at: folder, state: state, projectID: expectation.projectID) }
                let bound = try state.sourceURL(assetID: original.id)
                let identity = try VideoMedia.sourceIdentity(bound)
                guard identity.digest == original.digest, identity.length == original.byteLength,
                      linked || bound.resolvingSymlinksInPath().path.hasPrefix(library.resolvingSymlinksInPath().path + "/objects/") else {
                    throw ContractError.invalid("The recipient source differs from the original or used an outside locator.")
                }
            }
            let studio = Studio(root: library) { try ColorRenderer(backend: .cpu) }
            let clip = try state.clip(id: expectation.clipID)
            let grade = try state.grade(id: clip.workingGradeID)
            let range = try state.clipSourceRange(clipID: clip.id)
            let plan = try state.freezeLocalGrade(gradeID: grade.id, sourceRange: range)
            guard grade.id == expectation.gradeID, clip.acceptedGradeID == grade.id, grade.recipeDigest == expectation.gradeDigest,
                  studio.recipe?.globalLUT?.sha256 == expectation.lutDigest,
                  plan.dependencyDigests.contains(expectation.baselineDigest),
                  Set(expectation.maskDigests).isSubset(of: plan.dependencyDigests),
                  try renderDigest(studio) == expectation.renderDigest,
                  try await export(studio, to: folder.appending(path: "\(name) Replay.png")) == expectation.exportDigest else {
                throw ContractError.invalid("The recipient did not reproduce the frozen still grade and PNG16 output.")
            }
            try state.verifyIntegrity()
            print("\(name) recipient reproduced the approved grade, CPU render and PNG16; retained the LUT, both masks and all reference samples.")
        }
        print("Verified same-Mac portability at relocated paths with separate app launches and fresh libraries.")
    }

    private static func relink(_ original: Original, at folder: URL, state: ProjectCoordinator, projectID: UUID) throws {
        do {
            _ = try state.sourceURL(assetID: original.id)
            throw ContractError.invalid("A linked bundle carried an unexpected original locator.")
        } catch PersistenceError.missing {
            // The derivative references remain usable before original media relinking.
        }
        let url = folder.appending(path: "Originals").appending(path: original.name)
        let wrongFolder = folder.appending(path: "Wrong Originals")
        try FileManager.default.createDirectory(at: wrongFolder, withIntermediateDirectories: true)
        let wrongURL = wrongFolder.appending(path: original.name)
        var wrong = try Data(contentsOf: url)
        guard let first = wrong.first else { throw ContractError.invalid("The relink fixture is empty.") }
        wrong[wrong.startIndex] = first ^ 1
        try wrong.write(to: wrongURL, options: .withoutOverwriting)
        let revision = try state.project(id: projectID).revision
        do {
            _ = try state.relinkAsset(projectID: projectID, expectedRevision: revision, assetID: original.id, url: wrongURL)
            throw ContractError.invalid("Relink accepted same-name and same-length data with a different hash.")
        } catch PersistenceError.conflict {
            // Only the byte-identical original may satisfy this asset binding.
        }
        _ = try state.relinkAsset(projectID: projectID, expectedRevision: revision, assetID: original.id, url: url)
    }

    private static func referenceSamples(in state: ProjectCoordinator, projectID: UUID) throws -> [ReferenceSample] {
        try state.referenceSelection(projectID: projectID).map { item in
            let derivative = try StillMedia.open(state.artifact(digest: item.imageDigest))
            guard let index = item.sampleIndex, let time = item.sourceTime, let frameIndex = item.frameIndexDigest,
                  derivative.sourceDigest == item.imageDigest, derivative.width == item.width, derivative.height == item.height else {
                throw ContractError.invalid("A video reference derivative or presentation identity is missing.")
            }
            return ReferenceSample(id: item.id, index: index, time: time, imageDigest: item.imageDigest,
                frameIndexDigest: frameIndex, width: item.width, height: item.height, facets: item.facets, strength: item.strength)
        }
    }

    private static func renderDigest(_ studio: Studio) throws -> String {
        guard let image = studio.photo, let renderer = studio.renderer, let recipe = studio.recipe, let clip = studio.clip,
              studio.error == nil else { throw ContractError.invalid(studio.error ?? "The still could not render.") }
        let frame = try StillGradeFramePlan.render(image, recipe: recipe, lut: studio.lut(for: recipe),
            renderer: renderer, plan: studio.stillPreviewPlan(for: recipe, gradeID: clip.workingGradeID))
        return frame.rgba.withUnsafeBytes { ContentDigest.sha256(Data($0)) }
    }

    private static func export(_ studio: Studio, to destination: URL) async throws -> String {
        studio.exportStill(.png, to: destination)
        guard let task = studio.nativeExport?.task else { throw ContractError.invalid(studio.error ?? "The export did not start.") }
        await task.value
        guard studio.error == nil, let photo = studio.photo else {
            throw ContractError.invalid(studio.error ?? "The export did not complete.")
        }
        let png = try StillMedia.open(destination)
        guard let source = CGImageSourceCreateWithURL(destination as CFURL, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil), decoded.bitsPerComponent == 16,
              png.width == photo.width, png.height == photo.height, !png.profileWasDeclared else {
            throw ContractError.invalid("The PNG16 dimensions or colour profile changed.")
        }
        return png.sourceDigest
    }

    private static func makePhoto() throws -> Data {
        var rgba: [Float] = []
        for y in 0..<32 {
            for x in 0..<48 {
                rgba += [0.2 + Float(x) * 0.009, 0.14 + Float(y) * 0.016, 0.25, 1]
            }
        }
        return try StillMedia.encode(rgba, width: 48, height: 32, preset: .png)
    }

    private static func makeLUT() throws -> CubeLUT {
        var text = "LUT_3D_SIZE 17\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        for blue in 0...16 {
            for green in 0...16 {
                for red in 0...16 {
                    text += "\(0.04 + 0.86 * Double(red) / 16) \(0.02 + 0.82 * Double(green) / 16) \(0.01 + 0.93 * Double(blue) / 16)\n"
                }
            }
        }
        return try CubeLUT.parse(Data(text.utf8), inputProfile: .sRGB, outputProfile: .sRGB)
    }
}
#endif
