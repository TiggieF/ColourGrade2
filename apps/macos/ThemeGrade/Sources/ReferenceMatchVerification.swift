import AVFoundation
import CoreGraphics
import Darwin
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePersistence

@MainActor
enum ReferenceMatchVerification {
    static func run() -> Never {
        Task {
            do {
                let args = ProcessInfo.processInfo.arguments
                guard args.count == 7 || (args.count == 8 && args[7] == "--enhanced") else {
                    throw ContractError.invalid("Supply an empty output folder, a source photo, a reference photo, a source video and a reference video.")
                }
                let root = URL(fileURLWithPath: args[2], isDirectory: true)
                guard try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else {
                    throw ContractError.invalid("Use an empty output folder.")
                }
                let version: ReferenceFitVersion = args.count == 8 ? .enhanced : .baseline
                let buildInfo = try Bundle.main.url(forResource: "BuildInfo", withExtension: "json").map {
                    try CanonicalJSON.decode(JSONValue.self, from: Data(contentsOf: $0))
                } ?? .null
                let sources = [("photo", URL(fileURLWithPath: args[3])), ("video", URL(fileURLWithPath: args[5]))]
                let references = [("photo", URL(fileURLWithPath: args[4])), ("video", URL(fileURLWithPath: args[6]))]
                for (sourceKind, source) in sources {
                    for (referenceKind, reference) in references {
                        let caseRoot = root.appending(path: "\(sourceKind)-with-\(referenceKind)")
                        try FileManager.default.createDirectory(at: caseRoot, withIntermediateDirectories: false)
                        try await verify(root: caseRoot, source: source, isVideo: sourceKind == "video",
                                         reference: reference, videoReference: referenceKind == "video",
                                         version: version, buildInfo: buildInfo)
                    }
                }
                if version == .enhanced {
                    let shots = root.appending(path: "video-selected-shots")
                    try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: false)
                    try await verify(root: shots, source: sources[1].1, isVideo: true, reference: references[0].1,
                                     videoReference: false, version: version, buildInfo: buildInfo, multipleShots: true)
                }
                print("Verified four reference match exports at \(root.path)")
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Reference match verification failed: \(error.localizedDescription)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Reference match verification run loop exited.")
    }

    private static func verify(root: URL, source: URL, isVideo: Bool, reference: URL,
                               videoReference: Bool, version: ReferenceFitVersion, buildInfo: JSONValue,
                               multipleShots: Bool = false) async throws {
        let sourceDigest = try VideoMedia.sourceIdentity(source).digest
        let referenceDigest = try VideoMedia.sourceIdentity(reference).digest
        let library = root.appending(path: "Library")
        let studio = Studio(root: library) { try ColorRenderer(backend: .cpu) }
        guard let state = studio.coordinator, let renderer = studio.renderer else {
            throw ContractError.invalid(studio.error ?? "Missing verification dependencies.")
        }
        let movie = try await isVideo ? NativeCapabilities.inspectVideoForImport(source) : nil
        if let movie {
            studio.createProject(source.lastPathComponent)
            guard let project = studio.project else { throw ContractError.invalid("Video project could not be created.") }
            let coverage = movie.frameIndex.coverage
            let input = try VideoAssetInput(url: source, width: movie.orientedWidth, height: movie.orientedHeight,
                sourceStart: RationalTime(coverage.start), sourceEnd: RationalTime(coverage.end),
                frameIndex: CanonicalJSON.encode(movie.frameIndex), codec: movie.codec, bitDepth: movie.bitDepth,
                orientation: movie.orientation, expectedSourceDigest: movie.sha256, expectedByteLength: movie.byteLength)
            let recipe = RecipeV1(sourceAssetID: input.id, clipInstanceID: input.clipID, inputProfileID: .rec709)
            _ = try state.importVideo(projectID: project.id, expectedRevision: project.revision, asset: input, recipe: recipe)
            try studio.refreshProject(choose: input.clipID)
        } else {
            studio.importStill(source)
        }
        guard let project = studio.project, let clip = studio.clip, studio.error == nil else {
            throw ContractError.invalid(studio.error ?? "Could not import the source.")
        }
        let referenceTime: RationalTime?
        if videoReference {
            let video = try await NativeCapabilities.inspectVideoForImport(reference)
            let index = min(7, video.frameIndex.samples.count - 1)
            referenceTime = video.frameIndex.samples[index].pts
            let prepared = try await VideoReferenceCapture.prepare(source: video, indices: [index], renderer: renderer)
            _ = try prepared.publish(in: state, project: project, primary: index,
                                     facets: ReferenceInput.allFacets, strength: 1)
            try studio.refreshSavedReference()
            guard studio.primaryReference?.sampleIndex == index else {
                throw ContractError.invalid("The selected reference frame changed.")
            }
        } else {
            studio.importStill(reference, asReference: true)
            referenceTime = nil
        }
        guard studio.error == nil, let selected = studio.primaryReference, let target = studio.reference,
              try state.asset(id: selected.sourceAssetID).sha256 == referenceDigest else {
            throw ContractError.invalid(studio.error ?? "Could not bind the reference.")
        }

        let destination: URL
        let details: JSONValue
        let gradeID: UUID
        if let movie {
            var animatedShotStart: Int?
            if multipleShots {
                let samples = movie.frameIndex.samples
                let count = samples.count
                guard count >= 9, let revision = studio.project?.revision, var authored = studio.recipe else {
                    throw ContractError.invalid("The shot match needs at least nine source frames.")
                }
                let first = count / 3
                let end = 2 * count / 3
                var graded = authored.globalOps
                graded.highlightRGB = [0.08, 0, 0]
                authored.globalKeyframes = [
                    GradeKeyframe(sourceTime: samples[first].pts, ops: authored.globalOps, interpolation: .linear),
                    GradeKeyframe(sourceTime: samples[end - 1].pts, ops: graded, interpolation: .hold),
                    GradeKeyframe(sourceTime: samples[end].pts, ops: authored.globalOps, interpolation: .hold)
                ]
                let commit = try state.commitManualGrade(projectID: project.id, expectedRevision: revision,
                    clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: authored, label: "Authored highlight ramp")
                guard let rampRevision = commit.afterRevision else {
                    throw ContractError.invalid("The authored highlight ramp did not save.")
                }
                _ = try state.setShotMap(projectID: project.id, expectedRevision: rampRevision, clipID: clip.id,
                                         cutSamples: [first, end])
                try studio.refreshProject(choose: clip.id)
                animatedShotStart = first
            }
            let video = VideoStudio(studio: studio)
            defer { video.close() }
            video.reopenSelected()
            await video.operation?.value
            guard let baseGrade = video.clip?.workingGradeID else {
                throw ContractError.invalid(video.issue ?? "The current video grade could not be reopened.")
            }
            if let animatedShotStart {
                video.seek(animatedShotStart)
                try await waitForVideoPreview(video)
                do {
                    try video.fitOfflineReference(target, referenceID: selected.id, label: "Animated shot", version: version) { _ in }
                    throw ContractError.invalid("Reference matching accepted an animated shot.")
                } catch ContractError.invalid(let reason) where reason.contains("steady grade") {}
                guard video.operation == nil, try state.clip(id: clip.id).workingGradeID == baseGrade else {
                    throw ContractError.invalid("Refusing the animated shot started a fit or changed the grade.")
                }
                video.seek(0)
            }
            try await waitForVideoPreview(video)
            var pending: VideoReferenceMatch?
            var shotSelection: VideoShotReferenceSelection?
            if multipleShots {
                guard var selection = video.prepareOfflineShotMatch(), selection.shots.count == 3 else {
                    throw ContractError.invalid("Three shots could not be prepared.")
                }
                selection.selected = [0, 2]
                shotSelection = selection
                try video.fitOfflineShots(selection) { pending = $0 }
            } else {
                try video.fitOfflineReference(target, referenceID: selected.id, label: "Reference match", version: version) {
                    pending = $0
                }
            }
            await video.operation?.value
            guard let pending, try state.clip(id: clip.id).workingGradeID == baseGrade else {
                throw ContractError.invalid(video.issue ?? "The fit did not propose an unapplied video grade. \(video.status)")
            }
            video.seek(pending.reviewSample)
            try await waitForVideoPreview(video)
            let savedPreview = try previewDigest(video.image)
            let reviewStart = ContinuousClock.now
            let review = try await video.reviewOfflineReference(pending)
            let reviewTime = reviewStart.duration(to: .now)
            let candidatePreview = try previewDigest(review.after)
            guard try previewDigest(review.before) == savedPreview,
                  candidatePreview != savedPreview, try previewDigest(video.image) == savedPreview,
                  max(review.after.width, review.after.height) <= video.previewMaxEdge,
                  try state.clip(id: clip.id).workingGradeID == baseGrade else {
                throw ContractError.invalid("The reference review did not show a bounded candidate over the exact saved frame.")
            }
            try video.applyOfflineReference(pending, reviewed: review)
            try await waitForVideoPreview(video)
            guard try previewDigest(video.image) == candidatePreview, !video.referenceMatchIsCurrent(pending) else {
                throw ContractError.invalid("The applied video grade did not reproduce its review or invalidate the old candidate.")
            }
            print("Verified before/apply review on frame \(pending.reviewSample + 1), \(review.after.width) × \(review.after.height), \(reviewTime).")
            gradeID = pending.gradeID
            if let shotSelection {
                let recipe = try state.recipe(gradeID: gradeID)
                let base = try state.recipe(gradeID: baseGrade)
                let times = movie.frameIndex.samples.map(\.pts)
                for (index, shot) in shotSelection.shots.enumerated() {
                    let steady = recipe.resolved(at: times[shot.lowerBound]).globalOps
                    guard times[shot].allSatisfy({ time in
                        recipe.resolved(at: time).globalOps ==
                            (shotSelection.selected.contains(index) ? steady : base.resolved(at: time).globalOps)
                    }) else { throw ContractError.invalid("The match changed excluded video or animated a selected shot.") }
                }
                print("Verified the authored highlight ramp survives refusal and the match of adjacent steady shots.")
            }
            destination = root.appending(path: "matched.mov")
            video.preserveAudio = movie.audio?.supported == true
            video.exportVideo(.masterProRes422HQ, to: destination)
            guard let export = video.operationJob else {
                throw ContractError.invalid(video.issue ?? "The fitted video export did not start.")
            }
            await video.operation?.value
            guard try state.jobState(export) == .succeeded, let receipt = try state.jobOutput(export) else {
                throw ContractError.invalid(video.issue ?? "The fitted video export did not finish.")
            }
            let output = try await VideoMedia.inspect(destination)
            let coverage = movie.frameIndex.coverage
            guard output.frameIndex.samples.count == movie.frameIndex.samples.count,
                  zip(output.frameIndex.samples, movie.frameIndex.samples).allSatisfy({
                      $0.time == $1.time - coverage.start && $0.length == $1.length
                  }) else { throw ContractError.invalid("The matched video did not retain its presentation intervals.") }
            details = try CanonicalJSON.decode(JSONValue.self, from: receipt)
        } else {
            studio.fitSelectedReference(version: version)
            await studio.currentOperation?.value
            guard let pending = studio.candidates.first(where: { $0.label == "Reference match" }),
                  try state.clip(id: clip.id).workingGradeID == clip.workingGradeID else {
                throw ContractError.invalid(studio.error ?? "The fit did not propose an unapplied still grade. \(studio.status)")
            }
            gradeID = pending.gradeID
            studio.applyCandidate(pending)
            destination = root.appending(path: "matched.png")
            studio.exportStill(.png, to: destination)
            await studio.currentOperation?.value
            let image = try StillMedia.open(destination)
            guard studio.error == nil, image.width == studio.photo?.width, image.height == studio.photo?.height else {
                throw ContractError.invalid(studio.error ?? "The still export did not retain its full resolution.")
            }
            details = .object(["width": .number(Double(image.width)), "height": .number(Double(image.height))])
        }
        let reopened = try ProjectCoordinator(root: library)
        let recipeData = try CanonicalJSON.encode(reopened.recipe(gradeID: gradeID))
        guard try reopened.clip(id: clip.id).workingGradeID == gradeID,
              try reopened.referenceSelection(projectID: project.id).first == selected,
              try reopened.approvedExamples(projectID: project.id).isEmpty,
              try VideoMedia.sourceIdentity(source).digest == sourceDigest,
              try VideoMedia.sourceIdentity(reference).digest == referenceDigest else {
            throw ContractError.invalid("Grade replay, reference identity or approval boundaries changed.")
        }
        try recipeData.write(to: root.appending(path: "recipe.json"))
        let evidence = try CanonicalJSON.encode(JSONValue.object([
            "build_info": buildInfo, "fit_version": .string(version.rawValue), "source_sha256": .string(sourceDigest),
            "reference_sha256": .string(referenceDigest), "reference_frame_sha256": .string(selected.imageDigest),
            "reference_time": try CanonicalJSON.value(referenceTime),
            "grade": .uuid(gradeID), "recipe_sha256": .string(ContentDigest.sha256(recipeData)),
            "export_sha256": .string(try VideoMedia.sourceIdentity(destination).digest), "output": details
        ]))
        try evidence.write(to: root.appending(path: "evidence.json"))
        print("Verified \(root.lastPathComponent) with \(version.rawValue)")
    }

    private static func waitForVideoPreview(_ video: VideoStudio) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while video.sourcePreview == nil || video.showingPreviousPreview || video.preparingPreview {
            guard video.issue == nil, ContinuousClock.now < deadline else {
                throw ContractError.invalid(video.issue ?? "The exact source preview timed out.")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func previewDigest(_ image: CGImage?) throws -> String {
        guard let data = image?.dataProvider?.data else {
            throw ContractError.invalid("The reference review has no preview pixels.")
        }
        return ContentDigest.sha256(data as Data)
    }
}
