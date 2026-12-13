#if THEMEGRADE_VERIFICATION
import CoreGraphics
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia

@MainActor
enum StillCPUFallbackVerification {
    private enum SimulatedMetalFailure: Error { case unavailable }

    static func unavailableMetal() throws -> ColorRenderer {
        throw SimulatedMetalFailure.unavailable
    }

    static func run() -> Never {
        let arguments = ProcessInfo.processInfo.arguments
        do {
            guard arguments.count == 3, arguments[1] == "--verify-still-cpu-fallback" else {
                throw ContractError.invalid("Supply one tagged sRGB still with visible midtones.")
            }
            try verify(source: URL(fileURLWithPath: arguments[2]))
            exit(EXIT_SUCCESS)
        } catch {
            FileHandle.standardError.write(Data(("CPU fallback verification failed: " + error.localizedDescription + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }

    private static func verify(source: URL) throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("themegrade-cpu-fallback-" + UUID().uuidString,
                                                                  isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let sourceDigest = ContentDigest.sha256(try Data(contentsOf: source))

        let app = try openStudio(root: root)
        app.importStill(source)
        guard app.error == nil, app.profileRequest == nil, let image = app.photo, let preview = app.preview,
              image.sourceDigest == sourceDigest, let initialGrade = app.clip?.workingGradeID,
              let original = app.recipe, original.globalOps == .identity else {
            throw ContractError.invalid(app.error ?? "Studio did not import the tagged source with an identity recipe.")
        }
        let initialPreview = try viewerDigest(app, sample: preview)
        var expectedRecipe = original
        expectedRecipe.globalOps.exposureEV = 1
        app.edit { $0.exposureEV = 1 }
        app.commitDraft(label: "Exposure +1 EV")
        app.approveWorking()
        guard app.error == nil, let project = app.project, let clip = app.clip,
              clip.workingGradeID != initialGrade, clip.acceptedGradeID == clip.workingGradeID,
              let recipe = app.recipe, recipe == expectedRecipe, let grade = app.workingVersion else {
            throw ContractError.invalid(app.error ?? "Studio did not persist and approve the new +1 EV grade.")
        }
        let recipeBytes = try CanonicalJSON.encode(recipe)
        let recipeDigest = ContentDigest.sha256(recipeBytes)
        let gradedPreview = try viewerDigest(app, sample: preview)
        guard grade.recipeDigest == recipeDigest, gradedPreview != initialPreview else {
            throw ContractError.invalid("The stored recipe or rendered viewer did not reflect the adjustment.")
        }
        let rendered = try render(app, source: image, recipe: recipe)
        let output = try StillMedia.encode(rendered, width: image.width, height: image.height, preset: .png)
        let destination = root.appendingPathComponent("graded.png")
        try StillMedia.publish(output, to: destination)

        let reopened = try openStudio(root: root)
        guard reopened.error == nil, reopened.project?.id == project.id, reopened.clip?.id == clip.id,
              reopened.clip?.workingGradeID == grade.id, reopened.clip?.acceptedGradeID == grade.id,
              let reopenedRecipe = reopened.recipe, try CanonicalJSON.encode(reopenedRecipe) == recipeBytes,
              let reopenedSource = reopened.photo, reopenedSource.sourceDigest == sourceDigest,
              let reopenedPreview = reopened.preview,
              try viewerDigest(reopened, sample: reopenedPreview) == gradedPreview else {
            throw ContractError.invalid(reopened.error ?? "Studio replay did not restore the source, exact approved recipe and rendered viewer.")
        }
        let replay = try render(reopened, source: reopenedSource, recipe: reopenedRecipe)
        guard replay == rendered else {
            throw ContractError.invalid("The reopened CPU render changed the full-resolution pixels.")
        }
        let decoded = try StillMedia.open(destination)
        guard decoded.width == image.width, decoded.height == image.height else {
            throw ContractError.invalid("The PNG dimensions did not match the source.")
        }
        let peakError = zip(replay, decoded.rgba).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
        guard peakError <= 1.1 / 65535, ContentDigest.sha256(try Data(contentsOf: source)) == sourceDigest else {
            throw ContractError.invalid("The PNG exceeded PNG16 quantization or the source bytes changed.")
        }
        print("Verified simulated Metal acquisition failure and Studio CPU fallback on import and reopen")
        print("backend=cpu engine=\(RecipeV1.engineVersion) numerical_mode=float64_intermediates_float32_rgba")
        print("width=\(image.width) height=\(image.height) peak_png16_error=\(peakError)")
        print("source_sha256=\(sourceDigest) recipe_sha256=\(recipeDigest) preview_sha256=\(gradedPreview)")
        print("png16_sha256=\(ContentDigest.sha256(output))")
    }

    private static func openStudio(root: URL) throws -> Studio {
        var attemptedMetal = false
        let app = Studio(root: root) {
            attemptedMetal = true
            return try unavailableMetal()
        }
        guard attemptedMetal, app.renderBackend == .cpu, app.renderer?.backend == .cpu,
              app.coordinator != nil else {
            throw ContractError.invalid(app.error ?? "Studio did not start the native CPU renderer after Metal acquisition failed.")
        }
        return app
    }

    private static func viewerDigest(_ app: Studio, sample: StillImage) throws -> String {
        guard let preview = app.resultImage, preview.width == sample.width, preview.height == sample.height,
              let bytes = preview.dataProvider?.data else {
            throw ContractError.invalid(app.error ?? "Studio did not publish the rendered viewer image.")
        }
        return ContentDigest.sha256(bytes as Data)
    }

    private static func render(_ app: Studio, source: StillImage, recipe: RecipeV1) throws -> [Float] {
        guard let renderer = app.renderer else {
            throw ContractError.invalid("Studio has no renderer for the PNG check.")
        }
        let frame = try renderer.render(source.rgba, width: source.width, height: source.height,
                                        recipe: recipe, purpose: .export)
        guard frame.diagnostics.pixelCount == UInt64(source.width * source.height),
              frame.diagnostics.gpuElapsedNanoseconds == 0 else {
            throw ContractError.invalid("The CPU render diagnostics did not match the source dimensions or backend.")
        }
        return frame.rgba
    }
}
#endif
