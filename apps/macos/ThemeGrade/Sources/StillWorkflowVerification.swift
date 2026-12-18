#if THEMEGRADE_VERIFICATION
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
            guard app.profileRequest == nil, let still = app.photo, let preview = app.preview, app.recipe != nil else {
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
            if !real { try verifyNativeComparison(app, state: state, project: project, clip: clip) }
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
            let lut = try cpu.exportCube(recipe: updated)
            try lut.cube.write(to: root.appendingPathComponent("Look.cube"))
            _ = try CubeLUT.parse(Data(contentsOf: root.appendingPathComponent("Look.cube")), inputProfile: .sRGB, outputProfile: .sRGB)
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

    private static func verifyNativeComparison(_ app: Studio, state: ProjectCoordinator,
                                               project: ProjectRecord, clip: ClipRecord) throws {
        let originalRevision = try state.project(id: project.id).revision
        app.compareTreatments()
        guard app.candidates.count == 3, let first = app.comparisonPair,
              try state.project(id: project.id).revision == originalRevision else {
            throw ContractError.invalid(app.error ?? "Native comparison did not offer compatible immutable grades.")
        }
        app.skipComparison()
        guard app.comparisonPair == nil, app.canCompareAgain,
              try state.feedback(projectID: project.id).isEmpty else {
            throw ContractError.invalid("Skipping recorded feedback or lost the remaining comparison.")
        }
        app.requestNextComparison()
        guard let second = app.comparisonPair, first != second else {
            throw ContractError.invalid("The selector repeated the skipped pair.")
        }
        app.compareForTheme = true
        app.compareReason = "Equal on the frozen still"
        app.compare(.tie)
        app.compare(.left)
        app.compareTreatments()
        let ties = try state.feedback(projectID: project.id)
        guard app.comparisonPair == nil, !app.canCompareAgain,
              ties.count == 1, let tie = ties.first, tie.kind == "pairwise_judgment", tie.scope == .theme else {
            throw ContractError.invalid("The comparison budget or explicit tie was not preserved.")
        }
        let tiePayload = try CanonicalJSON.decode(JSONValue.self, from: state.artifact(digest: tie.payloadDigest))
        guard tiePayload["choice"] == .string("tie"), tiePayload["reason_text"] == .string("Equal on the frozen still"),
              tiePayload["left_grade_version_id"] == .uuid(second.leftGradeID),
              tiePayload["right_grade_version_id"] == .uuid(second.rightGradeID),
              tiePayload["source_range"] == (try CanonicalJSON.value(state.clipSourceRange(clipID: clip.id))),
              try state.clip(id: clip.id).workingGradeID == clip.workingGradeID else {
            throw ContractError.invalid("The tie changed the working grade or lost the displayed pair or source range.")
        }
        app.history(redo: false)
        app.history(redo: true)
        app.compareTreatments()
        guard app.comparisonPair != nil else { throw ContractError.invalid("A fresh edit did not get a comparison turn.") }
        app.compare(.neither)
        app.compare(.right)
        let judgments = try state.feedback(projectID: project.id)
        guard judgments.count == 2, let neither = judgments.last, neither.scope == .shot,
              try CanonicalJSON.decode(JSONValue.self, from: state.artifact(digest: neither.payloadDigest))["choice"] == .string("neither"),
              try state.approvedExamples(projectID: project.id).isEmpty,
              try state.clip(id: clip.id).acceptedGradeID == nil else {
            throw ContractError.invalid("Neither was converted into a preference or an approval.")
        }
        app.requestNextComparison()
        guard app.comparisonPair != nil else { throw ContractError.invalid("No comparison available for the stale edit check.") }
        let beforeUndo = try state.project(id: project.id)
        _ = try state.undoGrade(projectID: project.id, expectedRevision: beforeUndo.revision, clipID: clip.id)
        app.compare(.right)
        guard app.comparisonPair == nil, app.error?.contains("earlier edit") == true,
              try state.feedback(projectID: project.id).count == 2 else {
            throw ContractError.invalid("A stale comparison was recorded after the working grade changed.")
        }
        _ = try state.redoGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision, clipID: clip.id)
        app.error = nil
        try app.refreshProject()

        let restricted = try state.createTheme(name: "Restricted contrast fixture")
        let rule = ThemeRuleInput(target: "specific_parameter", preference: "Contrast at most one",
            mediaKind: "still", sourceProfileID: .sRGB, parameterPath: PlannerGradeParameter.contrast.rawValue,
            constraintOperator: "maximum", constraintValue: 1)
        let confirmed = try state.confirmThemeRule(themeID: restricted.id, expectedVersionID: restricted.currentVersionID, rule: rule)
        guard let restrictedVersion = confirmed.themeVersionID else { throw ContractError.invalid("Missing rule version.") }
        _ = try state.pinTheme(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                               themeID: restricted.id, themeVersionID: restrictedVersion)
        try app.refreshProject()
        let gradesBeforeRules = try state.grades(clipID: clip.id).count
        app.compareTreatments()
        guard app.candidates.count == 2, try state.grades(clipID: clip.id).count == gradesBeforeRules + 2,
              try app.candidates.allSatisfy({ candidate in
                  let grade = try state.grade(id: candidate.gradeID)
                  return try grade.themeID == restricted.id && grade.themeVersionID == restrictedVersion
                      && state.recipe(gradeID: grade.id).globalOps.contrast <= 1
              }) else {
            throw ContractError.invalid("The native pool included a candidate outside the pinned theme rule.")
        }
        guard let candidate = app.candidates.last else { throw ContractError.invalid("Missing applicable candidate.") }
        app.showComparisonCandidate(candidate.gradeID)
        guard try state.feedback(projectID: project.id).count == 2 else {
            throw ContractError.invalid("Previewing wrote a feedback event.")
        }
        app.applyCandidate(candidate)
        let afterApply = try state.feedback(projectID: project.id)
        guard afterApply.count == 3, afterApply.last?.kind == "candidate_selected", afterApply.last?.scope == .shot,
              try state.clip(id: clip.id).workingGradeID == candidate.gradeID,
              try state.clip(id: clip.id).acceptedGradeID == nil else {
            throw ContractError.invalid("Applying a candidate recorded a judgment or an approval.")
        }
        _ = try state.undoGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision, clipID: clip.id)
        _ = try state.pinTheme(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                               themeID: project.themeID, themeVersionID: project.themeVersionID)
        try app.refreshProject()
        guard app.comparisonPair == nil, app.candidates.isEmpty else {
            throw ContractError.invalid("Changing the theme pin retained a prior theme's comparison.")
        }
        print("Verified native comparison skip, distinct second offer, turn budget, theme tie, shot neither, stale context, pinned rules, preview and apply")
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
#endif

extension Studio {
    /// Every pixel of the open photo, read now. For checks only: the app shows `preview` and reads the rest when it needs it.
    var photo: StillImage? {
        guard preview != nil, let asset, let coordinator else { return nil }
        return try? fullPixels ?? SourceLibrary(coordinator).readStill(asset)
    }
}
