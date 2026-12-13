#if THEMEGRADE_VERIFICATION
import Darwin
import Foundation
import ImageIO
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

@MainActor
enum StillRegionVerification {
    private static let width = 1536
    private static let height = 256
    private static let protection = StillReferenceRectangle(62_500, 187_500, 312_500, 812_500)
    private static let sourceRegion = StillReferenceRectangle(500_000, 187_500, 875_000, 812_500)
    private static let referenceRegion = StillReferenceRectangle(250_000, 125_000, 750_000, 875_000)

    static func run() -> Never {
        Task {
            do {
                let arguments = ProcessInfo.processInfo.arguments
                guard arguments.count == 3 else {
                    throw ContractError.invalid("Supply an empty output directory for the still region verification.")
                }
                let root = URL(fileURLWithPath: arguments[2], isDirectory: true)
                guard try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else {
                    throw ContractError.invalid("Use an empty output directory for the still region verification.")
                }
                try await verify(at: root)
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Still region verification failed: \(error.localizedDescription)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Still region verification run loop exited.")
    }

    private static func verify(at root: URL) async throws {
        let originalURL = root.appending(path: "source.png")
        let referenceURL = root.appending(path: "reference.png")
        let sourceBytes = try fixture(reference: false)
        let referenceBytes = try fixture(reference: true)
        try sourceBytes.write(to: originalURL, options: .withoutOverwriting)
        try referenceBytes.write(to: referenceURL, options: .withoutOverwriting)
        let library = root.appending(path: "Library")
        let studio = Studio(root: library) { try ColorRenderer(backend: .cpu) }
        studio.importStill(originalURL)
        guard let state = studio.coordinator, let image = studio.photo, let origin = studio.clip,
              let project = studio.project, let initial = studio.recipe,
              let preview = studio.preview, preview.width < image.width, studio.error == nil else {
            throw ContractError.invalid(studio.error ?? "The tagged still fixture could not be opened.")
        }
        let baseline = try render(in: studio, image: image, recipe: initial, gradeID: origin.workingGradeID)
        try studio.protectStillRegion(protection)
        studio.edit { $0.exposureEV = -0.5 }
        studio.commitDraft(label: "Darken unprotected working area")
        guard let base = studio.recipe, let clip = studio.clip, let lock = base.appearanceLocks.first,
              base.appearanceLocks.count == 1, lock.baselineGradeVersionID == origin.workingGradeID,
              base.globalOps.exposureEV == -0.5, studio.error == nil else {
            throw ContractError.invalid(studio.error ?? "The saved grade did not bind the protected pixels to their original appearance.")
        }
        let before = try render(in: studio, image: image, recipe: base, gradeID: clip.workingGradeID)
        let lockCenter = ((height / 2) * width + width / 8) * 4
        let outsideCenter = ((height / 2) * width + width * 15 / 16) * 4
        guard before[lockCenter] == baseline[lockCenter], before[outsideCenter] < baseline[outsideCenter] - 0.02 else {
            throw ContractError.invalid("Pinning the still did not preserve its selected area during the global edit.")
        }
        studio.facets = [.exposure]
        studio.importStill(referenceURL, asReference: true)
        guard let reference = studio.primaryReference, studio.error == nil else {
            throw ContractError.invalid(studio.error ?? "The tagged regional reference could not be opened.")
        }
        studio.setStillReferenceRegion(referenceRegion, for: .reference)
        studio.setStillReferenceRegion(protection, for: .source)
        studio.fitSelectedStillRegions()
        await studio.analysis?.task.value
        guard studio.pendingStillRegionFit == nil, studio.error?.contains("E_LOCK_CONFLICT") == true,
              try state.clip(id: clip.id).workingGradeID == clip.workingGradeID else {
            throw ContractError.invalid(studio.error ?? "The regional fitter did not reject a match overlapping the lock.")
        }

        studio.error = nil
        studio.setStillReferenceRegion(sourceRegion, for: .source)
        let oldPreview = try previewDigest(studio)
        let firstFit = try await match(studio, baseGradeID: clip.workingGradeID)
        guard try previewDigest(studio) != oldPreview, try state.clip(id: clip.id).workingGradeID == clip.workingGradeID else {
            throw ContractError.invalid("The fit did not preview the regional grade before apply.")
        }
        let newReferenceRegion = StillReferenceRectangle(300_000, 125_000, 700_000, 875_000)
        studio.setStillReferenceRegion(newReferenceRegion, for: .reference)
        try verifyInvalidatedFit(studio, state: state, clip: clip, preview: oldPreview, edit: "rectangle")

        studio.setStillReferenceRegion(referenceRegion, for: .reference)
        let optionsFit = try await match(studio, baseGradeID: clip.workingGradeID)
        guard try previewDigest(studio) != oldPreview else {
            throw ContractError.invalid("The regional fit did not change the displayed preview.")
        }
        studio.strength = 0.5
        try studio.saveReferenceOptions()
        guard studio.primaryReference?.strength == 0.5 else {
            throw ContractError.invalid("The reference strength was not saved.")
        }
        try verifyInvalidatedFit(studio, state: state, clip: clip, preview: oldPreview, edit: "strength")

        studio.strength = reference.strength
        try studio.saveReferenceOptions()
        let finalFit = try await match(studio, baseGradeID: clip.workingGradeID)
        guard finalFit.gradeID != firstFit.gradeID, finalFit.gradeID != optionsFit.gradeID else {
            throw ContractError.invalid("A stale fit was returned as the new candidate.")
        }
        try studio.applyStillRegionFit()
        guard let recipe = studio.recipe, recipe.globalOps == base.globalOps, recipe.appearanceLocks == [lock],
              recipe.localLayers.count == 1, let layer = recipe.localLayers.first, layer.ops.exposureEV > 0,
              try state.clip(id: clip.id).workingGradeID == finalFit.gradeID else {
            throw ContractError.invalid("The fit did not save a bounded, positive exposure change with the protected region intact.")
        }
        let fitted = try render(in: studio, image: image, recipe: recipe, gradeID: finalFit.gradeID)
        let samples = try checkRegions(baseline: baseline, before: before, matched: fitted)
        let destination = root.appending(path: "matched.png")
        let peak = try await export(studio, to: destination, expected: fitted)

        let reopened = Studio(root: library) { try ColorRenderer(backend: .cpu) }
        guard let restored = reopened.photo, reopened.project?.id == project.id,
              reopened.clip?.workingGradeID == finalFit.gradeID, reopened.recipe == recipe,
              reopened.primaryReference == reference,
              try render(in: reopened, image: restored, recipe: recipe, gradeID: finalFit.gradeID) == fitted else {
            throw ContractError.invalid(reopened.error ?? "The reopened library did not reproduce the exact regional grade.")
        }
        let replay = root.appending(path: "matched-reopened.png")
        _ = try await export(reopened, to: replay, expected: fitted)
        let outputDigest = ContentDigest.sha256(try Data(contentsOf: destination))
        guard outputDigest == ContentDigest.sha256(try Data(contentsOf: replay)),
              try Data(contentsOf: originalURL) == sourceBytes, try Data(contentsOf: referenceURL) == referenceBytes,
              try state.approvedExamples(projectID: project.id).isEmpty else {
            throw ContractError.invalid("Offline export replay, source integrity or approval boundaries changed.")
        }
        try state.verifyIntegrity()
        let recipeBytes = try CanonicalJSON.encode(recipe)
        try recipeBytes.write(to: root.appending(path: "recipe.json"))
        let evidence = try CanonicalJSON.encode(JSONValue.object([
            "applied_grade": .uuid(finalFit.gradeID), "recipe_sha256": .string(ContentDigest.sha256(recipeBytes)),
            "source_sha256": .string(ContentDigest.sha256(sourceBytes)),
            "reference_sha256": .string(ContentDigest.sha256(referenceBytes)), "export_sha256": .string(outputDigest),
            "protected_samples": .number(Double(samples.protected)), "excluded_samples": .number(Double(samples.excluded)),
            "matched_samples": .number(Double(samples.matched)), "png16_max_error": .number(Double(peak)),
            "width": .number(Double(width)), "height": .number(Double(height))
        ]))
        try evidence.write(to: root.appending(path: "evidence.json"))
        print("Verified protected still grading, overlap rejection, stale invalidation, paired match and identical PNG16 export after offline reopen.")
        print("Protected pixels \(samples.protected), excluded pixels \(samples.excluded), brightened pixels \(samples.matched); PNG16 peak error \(peak).")
    }

    private static func match(_ studio: Studio, baseGradeID: UUID) async throws -> StillRegionFit {
        studio.fitSelectedStillRegions()
        await studio.analysis?.task.value
        guard let fit = studio.pendingStillRegionFit, fit.baseGradeID == baseGradeID, studio.error == nil else {
            throw ContractError.invalid(studio.error ?? "No valid paired-region candidate was produced. \(studio.status)")
        }
        return fit
    }

    private static func verifyInvalidatedFit(_ studio: Studio, state: ProjectCoordinator, clip: ClipRecord,
                                             preview: String, edit: String) throws {
        do {
            try studio.applyStillRegionFit()
        } catch ContractError.invalid {
            guard studio.stagedStillRegionFit == nil, studio.pendingStillRegionFit == nil,
                  try previewDigest(studio) == preview,
                  try state.clip(id: clip.id).workingGradeID == clip.workingGradeID else {
                throw ContractError.invalid("Changing the reference \(edit) did not discard its regional preview.")
            }
            return
        }
        throw ContractError.invalid("Changing the reference \(edit) left a stale fit applicable.")
    }

    private static func fixture(reference: Bool) throws -> Data {
        var pixels: [Float] = []
        pixels.reserveCapacity(width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let x = Float(column) / Float(width)
                let y = Float(row) / Float(height)
                let inReferenceRegion = (0.25..<0.75).contains(x) && (0.125..<0.875).contains(y)
                let value = reference ? (inReferenceRegion ? 0.48 + 0.06 * y : 0.08) : 0.28 + 0.12 * x + 0.06 * y
                pixels.append(contentsOf: [value, value * 0.92, value * 0.84, 1])
            }
        }
        return try StillMedia.encode(pixels, width: width, height: height, preset: .png)
    }

    private static func previewDigest(_ studio: Studio) throws -> String {
        guard let preview = studio.resultImage, let data = preview.dataProvider?.data else {
            throw ContractError.invalid("The region fit did not produce a still preview.")
        }
        return ContentDigest.sha256(data as Data)
    }

    private static func render(in studio: Studio, image: StillImage, recipe: RecipeV1, gradeID: UUID) throws -> [Float] {
        guard let renderer = studio.renderer else { throw ContractError.invalid("The CPU renderer is unavailable.") }
        let plan = try studio.stillPreviewPlan(for: recipe, gradeID: gradeID)
        return try StillGradeFramePlan.render(image, recipe: recipe, lut: studio.lut(for: recipe), renderer: renderer,
                                              plan: plan).rgba
    }

    private static func checkRegions(baseline: [Float], before: [Float], matched: [Float]) throws
        -> (protected: Int, excluded: Int, matched: Int) {
        let margin: Double = 0.02
        let unit = Double(StillReferenceRectangle.maximum)
        func contains(_ rect: StillReferenceRectangle, x: Double, y: Double, inset: Double) -> Bool {
            Double(rect.minX) / unit + inset <= x && x <= Double(rect.maxX) / unit - inset
                && Double(rect.minY) / unit + inset <= y && y <= Double(rect.maxY) / unit - inset
        }
        var protectedCount = 0, excludedCount = 0, matchedCount = 0
        for row in 0..<height {
            let y = (Double(row) + 0.5) / Double(height)
            for column in 0..<width {
                let x = (Double(column) + 0.5) / Double(width)
                let index = (row * width + column) * 4
                let rgb = index..<(index + 3)
                if contains(protection, x: x, y: y, inset: margin) {
                    guard rgb.allSatisfy({ matched[$0] == baseline[$0] }) else {
                        throw ContractError.invalid("The fitted grade changed a fully protected RGB sample.")
                    }
                    protectedCount += 1
                }
                if contains(sourceRegion, x: x, y: y, inset: margin) {
                    guard rgb.allSatisfy({ matched[$0] > before[$0] + 0.02 }) else {
                        throw ContractError.invalid("The selected source area did not brighten toward the selected reference.")
                    }
                    matchedCount += 1
                } else if !contains(sourceRegion, x: x, y: y, inset: -margin) {
                    guard rgb.allSatisfy({ matched[$0] == before[$0] }) else {
                        throw ContractError.invalid("The regional fit changed RGB outside the selected source area.")
                    }
                    excludedCount += 1
                }
                guard matched[index + 3] == before[index + 3] else {
                    throw ContractError.invalid("The regional fit changed source alpha.")
                }
            }
        }
        return (protectedCount, excludedCount, matchedCount)
    }

    private static func export(_ studio: Studio, to path: URL, expected: [Float]) async throws -> Float {
        studio.exportStill(.png, to: path)
        await studio.nativeExport?.task.value
        let decoded = try StillMedia.open(path)
        guard let source = CGImageSourceCreateWithURL(path as CFURL, nil),
              let png = CGImageSourceCreateImageAtIndex(source, 0, nil), png.bitsPerComponent == 16,
              decoded.width == width, decoded.height == height, studio.error == nil else {
            throw ContractError.invalid(studio.error ?? "The still match did not export at full resolution in PNG16.")
        }
        let peak = zip(expected, decoded.rgba).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
        guard peak <= 1.1 / 65535 else {
            throw ContractError.invalid("The reopened PNG differed from the fitted grade beyond PNG16 quantization.")
        }
        return peak
    }
}
#endif
