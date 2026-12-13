#if THEMEGRADE_VERIFICATION
import AVFoundation
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

@MainActor
enum VideoPortableTransferVerification {
    private struct Transfer: Codable {
        let projectID: UUID
        let clipID: UUID
        let assetID: UUID
        let sourceDigest: String
        let frameIndexDigest: String
        let gradeID: UUID
        let recipeDigest: String
        let baselineDigest: String
        let maskDigest: String
    }

    static func prepare(in folder: URL, state: ProjectCoordinator, projectID: UUID, clipID: UUID,
                        source: VideoSource) async throws {
        guard source.audio?.supported == true, source.audio?.sampleRate == 48_000, source.audio?.channels == 1,
              source.url.pathExtension == "mov" else {
            throw ContractError.invalid("The transfer fixture needs a rotated VFR MOV with a supported 48 kHz mono programme.")
        }
        let tracked = try state.clip(id: clipID)
        let recipe = try state.recipe(gradeID: tracked.workingGradeID)
        let asset = try state.asset(id: tracked.sourceAssetID)
        guard let layer = recipe.localLayers.first, let indexDigest = asset.frameIndexDigest else {
            throw ContractError.invalid("The authoring grade is missing its tracked layer or exact source index.")
        }
        _ = try state.pinAppearance(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            clipID: clipID, baseGradeID: tracked.workingGradeID, maskTrackID: layer.maskTrackID,
            maskRevisionDigest: layer.maskRevisionDigest, sourceRange: layer.sourceRange)
        let pinned = try state.clip(id: clipID)
        var edited = try state.recipe(gradeID: pinned.workingGradeID)
        edited.globalOps.exposureEV = -0.75
        _ = try state.commitManualGrade(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            clipID: clipID, baseGradeID: pinned.workingGradeID, recipe: edited, label: "Portable tracked appearance")
        let working = try state.clip(id: clipID)
        _ = try state.approveGrade(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
            clipID: clipID, gradeID: working.workingGradeID)

        let transfer = Transfer(projectID: projectID, clipID: clipID, assetID: asset.id, sourceDigest: source.sha256,
            frameIndexDigest: indexDigest, gradeID: working.workingGradeID,
            recipeDigest: try state.grade(id: working.workingGradeID).recipeDigest,
            baselineDigest: try state.grade(id: tracked.workingGradeID).recipeDigest,
            maskDigest: layer.maskRevisionDigest)
        try await export(transfer, state: state, source: source, to: folder.appending(path: "Author.mov"))
        try state.verifyIntegrity()
        _ = try state.exportProjectBundle(projectID: projectID, to: folder.appending(path: "Included.themegrade"),
                                          mediaPolicy: .includeSources)
        _ = try state.exportProjectBundle(projectID: projectID, to: folder.appending(path: "Linked.themegrade"),
                                          mediaPolicy: .linked)
        try CanonicalJSON.encode(transfer).write(to: folder.appending(path: "video-transfer.json"), options: .withoutOverwriting)
        print("Prepared linked and embedded deliveries of an approved tracked grade and its pinned appearance.")
    }

    static func replay(in folder: URL) async throws {
        let transfer = try CanonicalJSON.decode(Transfer.self,
            from: Data(contentsOf: folder.appending(path: "video-transfer.json")))
        for (name, linked) in [("Included", false), ("Linked", true)] {
            let library = folder.appending(path: "\(name) Recipient")
            guard !FileManager.default.fileExists(atPath: library.path) else {
                throw ContractError.invalid("Use a fresh video recipient library.")
            }
            let state = try ProjectCoordinator(root: library)
            let imported = try state.importBundle(from: folder.appending(path: "\(name).themegrade"))
            guard imported.projectID == transfer.projectID,
                  imported.linkedAssetIDs == (linked ? [transfer.assetID] : []) else {
                throw ContractError.invalid("The recipient did not keep the intended source material policy.")
            }
            let original = folder.appending(path: "Original.mov")
            if linked {
                try verifyMissingOriginal(transfer, state: state)
                let revision = try state.project(id: transfer.projectID).revision
                do {
                    _ = try state.relinkAsset(projectID: transfer.projectID, expectedRevision: revision,
                        assetID: transfer.assetID, url: folder.appending(path: "Wrong Original.mov"))
                    throw ContractError.invalid("Relink accepted same-length media with a different digest.")
                } catch PersistenceError.conflict {}
                try verifyMissingOriginal(transfer, state: state)
                _ = try state.relinkAsset(projectID: transfer.projectID, expectedRevision: revision,
                    assetID: transfer.assetID, url: original)
            }
            let boundURL = try state.sourceURL(assetID: transfer.assetID)
            let boundPath = boundURL.resolvingSymlinksInPath().path
            guard linked ? boundPath == original.resolvingSymlinksInPath().path :
                      boundPath.hasPrefix(library.resolvingSymlinksInPath().path + "/objects/") else {
                throw ContractError.invalid("The recipient used a source outside the intended new location.")
            }
            let source = try await VideoMedia.inspect(boundURL, expectedManagedDigest: transfer.sourceDigest)
            try await export(transfer, state: state, source: source, to: folder.appending(path: "\(name).mov"))
            try state.verifyIntegrity()
            print("\(name) replay retained the approved grade, tracked mask, pinned baseline and exact video source.")
        }
    }

    private static func verifyMissingOriginal(_ transfer: Transfer, state: ProjectCoordinator) throws {
        do {
            _ = try state.sourceURL(assetID: transfer.assetID)
            throw ContractError.invalid("The linked recipient resolved an original before exact relink.")
        } catch PersistenceError.missing {}
    }

    private static func export(_ transfer: Transfer, state: ProjectCoordinator, source: VideoSource,
                               to destination: URL) async throws {
        let clip = try state.clip(id: transfer.clipID)
        let asset = try state.asset(id: transfer.assetID)
        let grade = try state.grade(id: clip.workingGradeID)
        let recipe = try state.recipe(gradeID: grade.id)
        let range = try state.clipSourceRange(clipID: clip.id)
        let plan = try state.freezeLocalGrade(gradeID: grade.id, sourceRange: range)
        guard clip.workingGradeID == transfer.gradeID, clip.acceptedGradeID == transfer.gradeID,
              grade.recipeDigest == transfer.recipeDigest, source.sha256 == transfer.sourceDigest,
              asset.frameIndexDigest == transfer.frameIndexDigest,
              try ContentDigest.sha256(CanonicalJSON.encode(source.frameIndex)) == transfer.frameIndexDigest,
              recipe.localLayers.map(\.maskRevisionDigest) == [transfer.maskDigest],
              recipe.appearanceLocks.map(\.baselineRecipeDigest) == [transfer.baselineDigest],
              plan.dependencyDigests.contains(transfer.maskDigest), plan.dependencyDigests.contains(transfer.baselineDigest),
              source.orientation >= 5, source.frameIndex.isVariableFrameRate, source.audio?.supported == true else {
            throw ContractError.invalid("The portable video changed the approved recipe, exact time index or source bindings.")
        }
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
        let rate = VideoStudio.exactEncoderRate(source)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
            preset: .masterProRes422HQ, preserveAudio: true, expectedFrameRateNumerator: rate.0,
            expectedFrameRateDenominator: rate.1, sourcePixelFormat: source.decoderPixelFormat)
        let result = try await VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: ColorRenderer(backend: .cpu), lut: nil,
            destination: destination, options: options, geometry: geometry, localGrade: plan)
        guard result.frameCount == source.frameIndex.samples.count,
              result.audio?.sampleRate == 48_000, result.audio?.channels == 1,
              result.audio?.samplesAppended == 48_000 else {
            throw ContractError.invalid("The portable video master lost an indexed frame or source audio samples.")
        }
    }
}
#endif
