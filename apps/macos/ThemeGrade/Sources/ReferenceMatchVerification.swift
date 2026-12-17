#if THEMEGRADE_VERIFICATION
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
    private struct StudyCase: Decodable {
        struct Media: Decodable {
            enum Kind: String, Decodable { case photo, video }
            let kind: Kind
            let path: String
            let sampleIndex: Int?

            enum CodingKeys: String, CodingKey {
                case kind, path
                case sampleIndex = "sample_index"
            }

            func url(relativeTo directory: URL) throws -> URL {
                guard !path.isEmpty, (kind == .video) == (sampleIndex != nil),
                      sampleIndex.map({ $0 >= 0 }) ?? true else {
                    throw ContractError.invalid("A study media path needs a zero-based sample_index for video only.")
                }
                return URL(fileURLWithPath: path, relativeTo: directory).standardizedFileURL
            }
        }

        let version: Int
        let source: Media
        let reference: Media
        let allowedFacets: [String]
        let strength: Double
        let editableFollowUp: Bool?

        enum CodingKeys: String, CodingKey {
            case version, source, reference, strength
            case allowedFacets = "allowed_facets"
            case editableFollowUp = "editable_follow_up"
        }

        func validate() throws {
            guard version == 1, !allowedFacets.isEmpty, Set(allowedFacets).count == allowedFacets.count,
                  Set(allowedFacets).isSubset(of: Set(ReferenceInput.allFacets)),
                  strength.isFinite, (0...1).contains(strength) else {
                throw ContractError.invalid("Study cases require version 1, common fitter facets and a strength from 0 to 1.")
            }
        }

        var options: JSONValue { options(strength: strength) }

        func options(strength: Double) -> JSONValue {
            .object(["allowed_facets": .array(allowedFacets.sorted().map(JSONValue.string)),
                     "strength": .number(strength)])
        }
    }

    private struct StudyFit {
        let bytes: Data
        let result: JSONValue
        let candidate: OpsV1
        let sourceTime: RationalTime

        init(state: ProjectCoordinator, ticket: JobTicket?, request: StudyCase, version: ReferenceFitVersion,
             sourceTime: RationalTime, sourceDigest: String, referenceID: UUID, stillBase: OpsV1? = nil) throws {
            guard let ticket, ticket.method == "reference.fit", try state.jobState(ticket) == .succeeded,
                  let bytes = try state.jobOutput(ticket) else {
                throw ContractError.invalid("The native study fit did not finish successfully.")
            }
            let result = try CanonicalJSON.decode(JSONValue.self, from: bytes)
            // Photos are always fitted at full strength. The app then blends to the chosen strength.
            let options = stillBase == nil ? request.options : request.options(strength: 1)
            guard result["options"] == options, result["source_sha256"] == .string(sourceDigest),
                  result["reference_id"] == .uuid(referenceID),
                  result["source_time"] == (try CanonicalJSON.value(sourceTime)) else {
                throw ContractError.invalid("The native study fit differs from the requested options or media.")
            }
            self.bytes = bytes
            self.result = result
            let fitted = try version.candidate(from: result)
            self.candidate = stillBase.map { LiveMatch.blend(base: $0, full: fitted, strength: request.strength) } ?? fitted
            self.sourceTime = sourceTime
        }
    }

    static func run() -> Never {
        Task {
            do {
                let args = ProcessInfo.processInfo.arguments
                let isStudy = args.count == 5 && args[3] == "--study-case"
                guard isStudy || args.count == 7 || (args.count == 8 && args[7] == "--enhanced") else {
                    throw ContractError.invalid("Supply an empty output folder and four smoke media paths or --study-case CASE.json.")
                }
                let root = URL(fileURLWithPath: args[2], isDirectory: true)
                guard try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else {
                    throw ContractError.invalid("Use an empty output folder.")
                }
                let buildInfo = try Bundle.main.url(forResource: "BuildInfo", withExtension: "json").map {
                    try CanonicalJSON.decode(JSONValue.self, from: Data(contentsOf: $0))
                } ?? .null
                if isStudy {
                    try await exportStudyCase(URL(fileURLWithPath: args[4]), into: root, buildInfo: buildInfo)
                    print("Exported the baseline and enhanced native study pair at \(root.path)")
                    exit(EXIT_SUCCESS)
                }
                let version: ReferenceFitVersion = args.count == 8 ? .enhanced : .baseline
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

    private static func exportStudyCase(_ path: URL, into root: URL, buildInfo: JSONValue) async throws {
        let bytes = try Data(contentsOf: path)
        let study = try CanonicalJSON.decode(StudyCase.self, from: bytes)
        try study.validate()
        let directory = path.deletingLastPathComponent()
        let source = try study.source.url(relativeTo: directory)
        let reference = try study.reference.url(relativeTo: directory)
        let requestDigest = ContentDigest.sha256(bytes)
        var receipts: [[String: JSONValue]] = []
        for (name, version) in [("baseline", ReferenceFitVersion.baseline), ("enhanced", .enhanced)] {
            let folder = root.appending(path: name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let receipt = try await verify(root: folder, source: source, isVideo: study.source.kind == .video,
                                           reference: reference, videoReference: study.reference.kind == .video,
                                           version: version, buildInfo: buildInfo, study: study, studyDigest: requestDigest)
            receipts.append(receipt)
        }
        let sharedFields = ["source_sha256", "reference_sha256", "reference_frame_sha256", "reference_time"]
        guard sharedFields.allSatisfy({ receipts[0][$0] == receipts[1][$0] }) else {
            throw ContractError.invalid("The source or reference changed between the two study fits.")
        }
        try bytes.write(to: root.appending(path: "case-request.json"), options: .withoutOverwriting)
    }

    @discardableResult
    private static func verify(root: URL, source: URL, isVideo: Bool, reference: URL,
                               videoReference: Bool, version: ReferenceFitVersion, buildInfo: JSONValue,
                               multipleShots: Bool = false, study: StudyCase? = nil,
                               studyDigest: String? = nil) async throws -> [String: JSONValue] {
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
            let index = study?.reference.sampleIndex ?? min(7, video.frameIndex.samples.count - 1)
            guard video.frameIndex.samples.indices.contains(index) else {
                throw ContractError.invalid("The requested reference sample is outside the video index.")
            }
            referenceTime = video.frameIndex.samples[index].pts
            let prepared = try await VideoReferenceCapture.prepare(source: video, indices: [index], renderer: renderer)
            _ = try prepared.publish(in: state, project: project, primary: index,
                                     facets: study?.allowedFacets.sorted() ?? ReferenceInput.allFacets,
                                     strength: study?.strength ?? 1)
            try studio.refreshSavedReference()
            guard studio.primaryReference?.sampleIndex == index else {
                throw ContractError.invalid("The selected reference frame changed.")
            }
        } else {
            studio.importStill(reference, asReference: true)
            if let study {
                studio.facets = Set(study.allowedFacets.compactMap(ReferenceFacet.init(rawValue:)))
                studio.strength = study.strength
                try studio.saveReferenceOptions()
            }
            referenceTime = nil
        }
        guard studio.error == nil, let selected = studio.primaryReference, let target = studio.reference,
              try state.asset(id: selected.sourceAssetID).sha256 == referenceDigest else {
            throw ContractError.invalid(studio.error ?? "Could not bind the reference.")
        }

        let destination: URL
        let details: JSONValue
        let gradeID: UUID
        let studyFit: StudyFit?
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
            if let index = study?.source.sampleIndex {
                guard movie.frameIndex.samples.indices.contains(index) else {
                    throw ContractError.invalid("The requested source sample is outside the video index.")
                }
                video.seek(index)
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
            let fitTicket = video.operationJob
            await video.operation?.value
            guard video.issue == nil, try state.clip(id: clip.id).workingGradeID == baseGrade else {
                throw ContractError.invalid(video.issue ?? "Fitting changed the saved video grade before apply.")
            }
            if let study, let index = study.source.sampleIndex {
                let time = movie.frameIndex.samples[index].pts
                let fit = try StudyFit(state: state, ticket: fitTicket, request: study, version: version,
                                       sourceTime: time, sourceDigest: sourceDigest, referenceID: selected.id)
                let base = try state.recipe(gradeID: baseGrade).resolved(at: time).globalOps
                guard (pending == nil) == (fit.candidate == base),
                      pending.map({ $0.reviewSample == index }) ?? true else {
                    throw ContractError.invalid("The study result does not match the candidate or requested source sample.")
                }
                studyFit = fit
            } else {
                studyFit = nil
            }
            if let pending {
                try await verifyVideoReview(video, state: state, clipID: clip.id, baseGrade: baseGrade,
                                            pending: pending, requireChangedPixels: study == nil)
                gradeID = pending.gradeID
            } else if studyFit != nil {
                gradeID = baseGrade
            } else {
                throw ContractError.invalid("The fit did not propose an unapplied video grade. \(video.status)")
            }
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
            // This check measures the worker's fit, so a same-scene reference must not replace it.
            studio.fitSelectedReference(version: version, adjustable: true)
            let fitTicket = studio.analysis?.ticket
            await studio.analysis?.task.value
            guard studio.error == nil, try state.clip(id: clip.id).workingGradeID == clip.workingGradeID else {
                throw ContractError.invalid(studio.error ?? "Fitting changed the saved still grade before apply.")
            }
            let matchLabel = LiveMatch.label("Reference match", strength: studio.strength)
            // At 0% the preview equals the saved grade, so there is nothing to apply.
            let pending = studio.strength > 0 ? studio.candidates.first(where: { $0.label == matchLabel }) : nil
            if let study {
                let time = try state.clipSourceRange(clipID: clip.id).start
                let base = try state.recipe(gradeID: clip.workingGradeID).globalOps
                let fit = try StudyFit(state: state, ticket: fitTicket, request: study, version: version,
                                       sourceTime: time, sourceDigest: sourceDigest, referenceID: selected.id, stillBase: base)
                guard (pending == nil) == (fit.candidate == base) else {
                    throw ContractError.invalid("The study result does not match the proposed still candidate.")
                }
                studyFit = fit
            } else {
                studyFit = nil
            }
            if let pending {
                gradeID = pending.gradeID
                studio.applyCandidate(pending)
            } else if studyFit != nil {
                gradeID = clip.workingGradeID
            } else {
                throw ContractError.invalid("The fit did not propose an unapplied still grade. \(studio.status)")
            }
            destination = root.appending(path: "matched.png")
            studio.exportStill(.png, to: destination)
            await studio.nativeExport?.task.value
            let image = try StillMedia.open(destination)
            guard studio.error == nil, image.width == studio.photo?.width, image.height == studio.photo?.height else {
                throw ContractError.invalid(studio.error ?? "The still export did not retain its full resolution.")
            }
            details = .object(["width": .number(Double(image.width)), "height": .number(Double(image.height))])
        }
        let reopened = try ProjectCoordinator(root: library)
        let savedRecipe = try reopened.recipe(gradeID: gradeID)
        let recipeData = try CanonicalJSON.encode(savedRecipe)
        guard try reopened.clip(id: clip.id).workingGradeID == gradeID,
              try reopened.referenceSelection(projectID: project.id).first == selected,
              try reopened.approvedExamples(projectID: project.id).isEmpty,
              try VideoMedia.sourceIdentity(source).digest == sourceDigest,
              try VideoMedia.sourceIdentity(reference).digest == referenceDigest else {
            throw ContractError.invalid("Grade replay, reference identity or approval boundaries changed.")
        }
        try recipeData.write(to: root.appending(path: "recipe.json"))
        var evidence: [String: JSONValue] = [
            "build_info": buildInfo, "fit_version": .string(version.rawValue), "source_sha256": .string(sourceDigest),
            "reference_sha256": .string(referenceDigest), "reference_frame_sha256": .string(selected.imageDigest),
            "reference_time": try CanonicalJSON.value(referenceTime),
            "grade": .uuid(gradeID), "recipe_sha256": .string(ContentDigest.sha256(recipeData)),
            "export_sha256": .string(try VideoMedia.sourceIdentity(destination).digest), "output": details
        ]
        if let study {
            guard let studyFit, let studyDigest,
                  savedRecipe.resolved(at: studyFit.sourceTime).globalOps == studyFit.candidate else {
                throw ContractError.invalid("The reopened study grade differs from the completed fit.")
            }
            let keptBase = gradeID == clip.workingGradeID
            evidence["study_fit"] = .object([
                "case_sha256": .string(studyDigest), "options": study.options,
                "source_sample_index": try CanonicalJSON.value(study.source.sampleIndex),
                "source_time": try CanonicalJSON.value(studyFit.sourceTime),
                "reference_sample_index": try CanonicalJSON.value(study.reference.sampleIndex),
                "outcome": .string(keptBase ? "kept_base" : "applied"),
                "worker_fit_status": studyFit.result["fit_status"] ?? .null,
                "worker_result_sha256": .string(ContentDigest.sha256(studyFit.bytes))
            ])
            try studyFit.bytes.write(to: root.appending(path: "fit-result.json"))
            if study.editableFollowUp == true {
                evidence["editable_starter"] = try await verifyEditableStarter(state: reopened, projectID: project.id,
                    clip: clip, reference: selected, gradeID: gradeID, recipe: savedRecipe, author: destination,
                    output: details, media: study.source, root: root)
            }
        }
        try CanonicalJSON.encode(JSONValue.object(evidence)).write(to: root.appending(path: "evidence.json"))
        print("Verified \(root.lastPathComponent) with \(version.rawValue)")
        return evidence
    }

    private static func verifyEditableStarter(
        state: ProjectCoordinator, projectID: UUID, clip: ClipRecord, reference: SelectedReferenceRecord,
        gradeID: UUID, recipe: RecipeV1, author: URL, output: JSONValue, media: StudyCase.Media, root: URL
    ) async throws -> JSONValue {
        let bundle = root.appending(path: "starter.themegrade")
        _ = try state.exportProjectBundle(projectID: projectID, to: bundle, mediaPolicy: .includeSources)
        let files = FileManager.default
        let scratch = root.appending(path: ".starter-verification", directoryHint: .isDirectory)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: scratch) }
        let library = scratch.appending(path: "Library", directoryHint: .isDirectory)
        let recipient = try ProjectCoordinator(root: library)
        let imported = try recipient.importBundle(from: bundle)
        let current = try recipient.clip(id: clip.id)
        guard imported.projectID == projectID, imported.linkedAssetIDs.isEmpty, current.workingGradeID == gradeID,
              current.acceptedGradeID == (try state.clip(id: clip.id)).acceptedGradeID,
              try recipient.recipe(gradeID: gradeID) == recipe,
              try recipient.referenceSelection(projectID: projectID).first == reference,
              try recipient.approvedExamples(projectID: projectID).isEmpty else {
            throw ContractError.invalid("The editable starter did not reopen the exact working grade and reference selection.")
        }
        for id in Set([clip.sourceAssetID, reference.sourceAssetID]) {
            let expected = try state.asset(id: id)
            let managed = try recipient.sourceURL(assetID: id)
            let original = try VideoMedia.sourceIdentity(managed)
            let contentRoot = library.resolvingSymlinksInPath().path + "/objects/"
            guard managed.resolvingSymlinksInPath().path.hasPrefix(contentRoot),
                  original.digest == expected.sha256, original.length == expected.byteLength else {
                throw ContractError.invalid("The editable starter used a different source or an outside media locator.")
            }
        }
        let replay = scratch.appending(path: "replay." + author.pathExtension)
        if let index = media.sampleIndex {
            let managed = try recipient.sourceURL(assetID: clip.sourceAssetID)
            let source = try await VideoMedia.inspect(managed, expectedManagedDigest: recipient.asset(id: clip.sourceAssetID).sha256)
            let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
            let rate = VideoStudio.exactEncoderRate(source)
            let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: source.frameIndex.coverage,
                preset: .masterProRes422HQ, preserveAudio: source.audio?.supported == true,
                expectedFrameRateNumerator: rate.0, expectedFrameRateDenominator: rate.1,
                sourcePixelFormat: source.decoderPixelFormat)
            let result = try await VideoStudio.encodeVideo(source: source, recipe: recipe, renderer: ColorRenderer(backend: .cpu),
                lut: nil, destination: replay, options: options, geometry: geometry)
            let first = try await VideoMedia.inspect(author)
            let second = try await VideoMedia.inspect(replay)
            let replayAudio: JSONValue = result.audio.map { .string(String($0.samplesAppended)) } ?? .null
            guard first.frameIndex == second.frameIndex, first.codec == second.codec, first.bitDepth == second.bitDepth,
                  first.width == second.width, first.height == second.height, replayAudio == output["audio_samples"],
                  first.frameIndex.samples.indices.contains(index),
                  try await renderedStudyFrame(first, index) == renderedStudyFrame(second, index) else {
                throw ContractError.invalid("The editable starter's ProRes replay changed the typed output or selected frame.")
            }
        } else {
            let studio = Studio(root: library) { try ColorRenderer(backend: .cpu) }
            studio.exportStill(.png, to: replay)
            await studio.nativeExport?.task.value
            guard studio.error == nil, try VideoMedia.sourceIdentity(author).digest == VideoMedia.sourceIdentity(replay).digest else {
                throw ContractError.invalid("The editable starter did not reproduce the exact PNG16 export.")
            }
        }
        try recipient.verifyIntegrity()
        return .object([
            "checksums_sha256": .string(ContentDigest.sha256(try Data(contentsOf: bundle.appending(path: "checksums.json")))),
            "replay_export_sha256": .string(try VideoMedia.sourceIdentity(replay).digest)
        ])
    }

    private static func renderedStudyFrame(_ video: VideoSource, _ index: Int) async throws -> [Float] {
        let sample = video.frameIndex.samples[index]
        let reader = try await VideoMedia.openFrameSource(video, startingAt: sample.time)
        while let frame = try reader.frame() {
            if frame.pts == sample.time { return frame.rgba }
            if frame.pts > sample.time { break }
        }
        throw ContractError.invalid("The selected editable starter output frame could not be decoded.")
    }

    private static func verifyVideoReview(_ video: VideoStudio, state: ProjectCoordinator, clipID: UUID,
                                          baseGrade: UUID, pending: VideoReferenceMatch,
                                          requireChangedPixels: Bool) async throws {
        video.seek(pending.reviewSample)
        try await waitForVideoPreview(video)
        let savedPreview = try previewDigest(video.image)
        let reviewStart = ContinuousClock.now
        let review = try await video.reviewOfflineReference(pending)
        let reviewTime = reviewStart.duration(to: .now)
        let candidatePreview = try previewDigest(review.after)
        guard try previewDigest(review.before) == savedPreview,
              (!requireChangedPixels || candidatePreview != savedPreview), try previewDigest(video.image) == savedPreview,
              max(review.after.width, review.after.height) <= video.previewMaxEdge,
              try state.clip(id: clipID).workingGradeID == baseGrade else {
            throw ContractError.invalid("The reference review did not show a bounded candidate over the exact saved frame.")
        }
        try video.applyOfflineReference(pending, reviewed: review)
        try await waitForVideoPreview(video)
        guard try previewDigest(video.image) == candidatePreview, !video.referenceMatchIsCurrent(pending) else {
            throw ContractError.invalid("The applied video grade did not reproduce its review or invalidate the old candidate.")
        }
        print("Verified before/apply review on frame \(pending.reviewSample + 1), \(review.after.width) × \(review.after.height), \(reviewTime).")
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
#endif
