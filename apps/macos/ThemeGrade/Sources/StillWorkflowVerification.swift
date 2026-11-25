import AppKit
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

@MainActor
enum StillWorkflowVerification {
    static func run() -> Never {
        report {
            let arguments = ProcessInfo.processInfo.arguments
            let root = URL(fileURLWithPath: arguments[2], isDirectory: true)
            let app = Studio(root: root)
            guard let state = app.coordinator, let renderer = app.renderer, let worker = app.worker,
                  let sample = Bundle.main.url(forResource: "tagged_srgb_2x2", withExtension: "png", subdirectory: "Fixtures") else {
                throw ContractError.invalid("The packaged renderer, storage or fixture is unavailable.")
            }
            let real = arguments.count >= 4
            let sourceURL = real ? URL(fileURLWithPath: arguments[3]) : sample
            let originalHash = ContentDigest.sha256(try Data(contentsOf: sourceURL))
            app.importStill(sourceURL, declareSRGB: false)
            guard app.profileRequest == nil, let still = app.photo, let preview = app.preview, let original = app.recipe else {
                throw ContractError.invalid(app.error ?? "App still import did not produce a declared image.")
            }
            let warmStart = ProcessInfo.processInfo.systemUptime
            app.edit { $0.exposureEV = 1 }
            app.commitDraft(label: "Exposure +1 EV")
            let elapsed = ProcessInfo.processInfo.systemUptime - warmStart
            guard let updated = app.recipe, updated.globalOps.exposureEV == 1,
                  let clip = app.clip, let project = app.project else {
                throw ContractError.invalid(app.error ?? "The app adjustment did not commit.")
            }
            let cpu = try ColorRenderer(backend: .cpu)
            let encoded = try cpu.render(still.rgba, width: still.width, height: still.height, recipe: updated)
            guard encoded.rgba != still.rgba else { throw ContractError.invalid("The adjusted pixels match the source.") }
            let recipeBytes = try CanonicalJSON.encode(updated)
            let replay = try CanonicalJSON.encode(JSONValue.object([
                "project": .uuid(project.id), "clip": .uuid(clip.id), "grade": .uuid(clip.workingGradeID),
                "source_sha256": .string(originalHash), "recipe_sha256": .string(ContentDigest.sha256(recipeBytes)),
                "render_sha256": .string(ContentDigest.sha256(encoded.rgba.withUnsafeBytes { Data($0) }))
            ]))
            try replay.write(to: root.appendingPathComponent("replay-expectation.json"))

            let scope = try app.refreshScope()
            let item = WorkerInput(filename: "source.rgba", bytes: preview.floatData,
                                   mediaType: "application/x-themegrade-rgbaf32le", role: "source")
            let sourceInfo = item.image(width: preview.width, height: preview.height, profile: .sRGB)
            let describe = try worker.run(method: "analysis.describe", scope: scope, payload: .object(["image": sourceInfo]), inputs: [item])
            guard let descriptor = describe["descriptor"] else { throw WorkerError.protocolFailure }
            let beforeCandidates = try state.project(id: project.id).revision
            app.recordedComparison()
            guard app.candidates.count == 2,
                  try state.project(id: project.id).revision == beforeCandidates else {
                throw ContractError.invalid(app.error ?? "The candidate siblings were not materialized as append-only grades.")
            }
            app.compare(.tie)
            app.compare(.neither)
            guard try state.approvedExamples(projectID: project.id).isEmpty else {
                throw ContractError.invalid("Comparison generated an approval.")
            }
            app.approveWorking()
            guard try state.approvedExamples(projectID: project.id).isEmpty else {
                throw ContractError.invalid("Shot approval generated theme evidence.")
            }
            let approved = try state.project(id: project.id)
            let sourcePNG = try StillMedia.encode(preview.rgba, width: preview.width, height: preview.height, preset: .png)
            let graded = try renderer.render(preview.rgba, width: preview.width, height: preview.height, recipe: updated)
            let resultPNG = try StillMedia.encode(graded.rgba, width: preview.width, height: preview.height, preset: .png)
            let remembered = try state.rememberGrade(projectID: project.id, expectedRevision: approved.revision,
                                                     clipID: clip.id, gradeID: clip.workingGradeID,
                                                     sourcePreview: sourcePNG, resultPreview: resultPNG,
                                                     descriptor: CanonicalJSON.encode(descriptor))
            guard remembered.state == .succeeded, try state.approvedExamples(projectID: project.id).count == 1 else {
                throw ContractError.invalid("An explicit remembered grade did not become an example.")
            }
            let foreignTheme = try state.createTheme(name: "Isolated")
            let foreign = try state.createProject(name: "Unrelated footage", themeID: foreignTheme.id)
            guard try state.approvedExamples(projectID: foreign.id).isEmpty else {
                throw ContractError.invalid("Theme evidence leaked into another theme.")
            }
            let pinned = try state.project(id: project.id)
            guard let example = try state.approvedExamples(projectID: project.id).first else {
                throw ContractError.invalid("No eligible example was found after the theme update.")
            }
            let query = JSONValue.object([
                "query_descriptor": descriptor, "selected_example_id": .null,
                "examples": .array([.object(["approved_example_id": .uuid(example.id), "theme_id": .uuid(pinned.themeID),
                    "theme_version_id": .uuid(pinned.themeVersionID), "explicit_theme_approval": .bool(true),
                    "revoked": .bool(false), "available": .bool(true), "descriptor": descriptor])])
            ])
            let retrieval = try state.beginJob(projectID: pinned.id, expectedRevision: pinned.revision,
                                               method: "analysis.retrieve", input: CanonicalJSON.encode(query))
            let retrievalScope = WorkerScope(jobID: retrieval.jobID, attemptID: retrieval.attemptID,
                projectID: pinned.id, revision: pinned.revision, sourceAssetID: scope.sourceAssetID,
                sourceDigest: scope.sourceDigest, clipInstanceID: scope.clipInstanceID,
                mappingID: scope.mappingID, gradeID: scope.gradeID, themeID: pinned.themeID, themeVersionID: pinned.themeVersionID)
            let found = try worker.run(method: "analysis.retrieve", scope: retrievalScope, payload: query)
            guard found["examples"]?.arrayValue?.first?["approved_example_id"] == .uuid(example.id),
                  try state.finishJob(retrieval, output: CanonicalJSON.encode(found)) == .succeeded else {
                throw ContractError.invalid("Same-theme retrieval did not return the approved example.")
            }
            print("Verified durable same-theme retrieval job")
            if real && arguments.count >= 5 {
                let target = try StillMedia.open(URL(fileURLWithPath: arguments[4])).preview()
                let reference = WorkerInput(filename: "reference.rgba", bytes: target.floatData,
                    mediaType: "application/x-themegrade-rgbaf32le", role: "reference")
                let fit = try worker.run(method: "reference.fit", scope: scope, payload: .object([
                    "source_image": sourceInfo,
                    "reference_image": reference.image(width: target.width, height: target.height, profile: .sRGB),
                    "base_recipe": try CanonicalJSON.value(updated), "base_recipe_digest": .string(ContentDigest.sha256(recipeBytes)),
                    "reference_id": .uuid(UUIDv7.make()),
                    "options": .object(["allowed_facets": .array([.string("palette"), .string("contrast")]), "strength": .number(1)]),
                    "fit_bounds": .object([:]), "source_time": .object(["ticks": .string("0"), "timescale": .number(1)]),
                    "global_lut_vertices": .null
                ]), inputs: [item, reference])
                guard let result = fit["candidate_ops"] else { throw WorkerError.protocolFailure }
                let fitted = try CanonicalJSON.decode(OpsV1.self, from: CanonicalJSON.encode(result))
                guard fitted.exposureEV == updated.globalOps.exposureEV else {
                    throw ContractError.invalid("The reference fitter changed an unselected exposure.")
                }
                print("Verified real-still reference fit with unselected controls preserved")
            }
            let sourceRecord = try state.asset(id: clip.sourceAssetID)
            let export = OutputBinding(preset: StillExportPreset.png.rawValue, outputProfile: .sRGB,
                mediaKind: "still", container: "png", contentWidth: still.width, contentHeight: still.height,
                encodedWidth: still.width, encodedHeight: still.height, alphaPolicy: "preserve",
                background: nil, imageQuality: nil, video: .null, audio: .null, frameRate: .null,
                platform: .object(["bit_depth": .number(16)]))
            let snapshot = try NativeExportSnapshot.freeze(state: state, project: pinned, clip: clip, asset: sourceRecord,
                                                            recipe: updated, output: export)
            try snapshot.write(to: root.appendingPathComponent("export-snapshot.json"))
            let frozenJob = try state.beginJob(projectID: pinned.id, expectedRevision: pinned.revision,
                                                method: "export", input: snapshot)
            guard try state.jobInput(frozenJob) == snapshot else {
                throw ContractError.invalid("The still export job changed its frozen snapshot.")
            }
            let pngBytes = try StillMedia.encode(encoded.rgba, width: still.width, height: still.height, preset: .png)
            let jpegBytes = try StillMedia.encode(encoded.rgba, width: still.width, height: still.height, preset: .jpeg,
                                                 background: [0, 0, 0])
            let exported = root.appendingPathComponent("graded.png")
            try StillMedia.publish(pngBytes, to: exported)
            try StillMedia.publish(jpegBytes, to: root.appendingPathComponent("graded.jpg"))
            let resultDigest = ContentDigest.sha256(pngBytes)
            guard try state.finishJob(frozenJob, output: CanonicalJSON.encode(JSONValue.object([
                "output_sha256": .string(resultDigest)
            ]))) == .succeeded else {
                throw ContractError.invalid("The still export did not record its successful receipt.")
            }
            let readback = try StillMedia.open(exported)
            guard readback.width == still.width, readback.height == still.height else {
                throw ContractError.invalid("The published PNG dimensions changed.")
            }
            let peak = zip(encoded.rgba, readback.rgba).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
            guard peak <= 1.1 / 65535 else {
                throw ContractError.invalid("PNG16 coded pixels exceeded one integer code step: \(peak)")
            }
            let lut = try cpu.exportCube(recipe: original)
            try StillMedia.publishBundle(["grade.cube": lut.cube, "manifest.json": lut.manifest],
                                         to: root.appendingPathComponent("LUT"))
            let hashAfter = ContentDigest.sha256(try Data(contentsOf: sourceURL))
            guard originalHash == hashAfter else { throw ContractError.invalid("The original source bytes changed.") }
            print("Verified original SHA-256 \(originalHash)")
            print("Verified app import, +1 EV recipe, worker descriptor, comparison, explicit theme evidence, isolation, PNG16, JPEG and 3D LUT")
            print("PNG16 max normalized error \(peak), LUT \(lut.size)³, app adjustment and save \(elapsed * 1000) ms")
            print("Evidence \(root.path)")
        }
    }

    static func reopen() -> Never {
        report {
            let root = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[2], isDirectory: true)
            let data = try Data(contentsOf: root.appendingPathComponent("replay-expectation.json"))
            let controls = try CanonicalJSON.decode(JSONValue.self, from: data)
            guard let id = controls["grade"]?.stringValue.flatMap(UUID.init(uuidString:)),
                  let projectID = controls["project"]?.stringValue.flatMap(UUID.init(uuidString:)) else {
                throw ContractError.invalid("Replay evidence is incomplete.")
            }
            let app = Studio(root: root)
            app.selectProject(projectID)
            guard let state = app.coordinator, let source = app.photo, let clip = app.clip, clip.workingGradeID == id else {
                throw ContractError.invalid(app.error ?? "The application could not reopen the expected still and working grade.")
            }
            let recipe = try state.recipe(gradeID: id)
            let cpu = try ColorRenderer(backend: .cpu)
            let reopened = try cpu.render(source.rgba, width: source.width, height: source.height, recipe: recipe)
            let output = ContentDigest.sha256(reopened.rgba.withUnsafeBytes { Data($0) })
            let digest = ContentDigest.sha256(try CanonicalJSON.encode(recipe))
            guard controls["recipe_sha256"] == .string(digest), controls["render_sha256"] == .string(output),
                  controls["source_sha256"] == .string(source.sourceDigest) else {
                throw ContractError.invalid("Offline source, recipe or rendered pixel digest changed.")
            }
            print("Verified separate-process offline replay, recipe \(digest), render \(output)")
        }
    }

    private static func report(_ body: () throws -> Void) -> Never {
        do {
            try body()
            exit(EXIT_SUCCESS)
        } catch {
            FileHandle.standardError.write(Data(("Verification failed: " + error.localizedDescription + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }
}
