#if THEMEGRADE_VERIFICATION
import AVFoundation
import CoreGraphics
import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning
import ThemeGradeWorkflows

@MainActor
enum SpatialVideoBenchmark {
    enum Mode { case timing, cache, pressure }

    private enum UHDWorkload: String {
        case short = "--continuous-uhd"
        case extended = "--extended-uhd"
        case minute = "--minute-uhd"

        var frameCount: Int {
            switch self {
            case .short: 48
            case .extended: 144
            case .minute: 1_440
            }
        }

        var chunkFrameLimit: Int {
            switch self {
            case .short: 48
            case .extended: 64
            case .minute: MinuteTrackingProxies.cycleFrames + 1
            }
        }

        var expectedChunkStarts: [Int] { Array(stride(from: 0, to: frameCount - 1, by: chunkFrameLimit - 1)) }

        var modelSamples: [Int] {
            switch self {
            case .short: [0, 23, 47, 12, 0]
            case .extended: [0, 62, 63, 64, 125, 126, 127, 143, 0]
            case .minute: [0, 719, 720, 721, 1_439, 0]
            }
        }

        var playbackTimeout: Duration { self == .short ? .seconds(20) : .seconds(120) }
    }

    private struct MinuteTrackingProxies: Sendable {
        static let cycleFrames = 120

        let raster: MaskRasterSize
        let digest: String
        let frames: [Data]

        init(url: URL) throws {
            let raster = try MaskRasterSize(orientedSourceWidth: 3840, orientedSourceHeight: 2160)
            let pixelCount = raster.width * raster.height
            let luma = try Data(contentsOf: url, options: .mappedIfSafe)
            guard luma.count == Self.cycleFrames * pixelCount else {
                throw ContractError.invalid("Provide one 120-frame cycle of 512 × 288 neutral Rec.709 luma.")
            }
            let lut = (0...255).map { code in
                let signal = min(1, max(0, (Double(code) - 16) / 219))
                let linear = Float(pow(signal, 2.4))
                return SIMD4<Float>(linear, linear, linear, 1)
            }
            self.raster = raster
            digest = ContentDigest.sha256(luma)
            frames = luma.withUnsafeBytes { sourceBytes in
                let source = sourceBytes.bindMemory(to: UInt8.self)
                return (0..<Self.cycleFrames).map { index in
                    var frame = Data(count: pixelCount * MemoryLayout<SIMD4<Float>>.stride)
                    frame.withUnsafeMutableBytes { targetBytes in
                        let target = targetBytes.bindMemory(to: SIMD4<Float>.self)
                        for pixel in 0..<pixelCount {
                            target[pixel] = lut[Int(source[index * pixelCount + pixel])]
                        }
                    }
                    return frame
                }
            }
        }
    }

    private struct PreviewSample: Encodable {
        let requestToSourceReadyMS: Double
        let sourceReadyToImageReadyMS: Double
        let imageReadyToViewportAssignmentMS: Double
        let requestToImageReadyMS: Double
        let requestToViewportAssignmentMS: Double
        let reusedProxy: Bool
    }

    private struct PreviewSeries: Encodable {
        let recipeSHA256: String
        let maskManifestSHA256: [String]
        let proxyWidth: Int
        let proxyHeight: Int
        let firstActiveRequest: PreviewSample
        let warmupCount: Int
        let warmed: [PreviewSample]
        let originalSHA256: String
        let brighterGradeSHA256: String
        let darkerGradeSHA256: String
    }

    private struct ExportRun: Encodable {
        let mode: String
        let snapshotSHA256: String
        let outputSHA256: String?
        let outputBytes: Int64?
        let sourceFrameCount: Int
        let sourceSeconds: Double
        let freezeAndReserveMS: Double
        let workUntilJobSettledMS: Double
        let totalMS: Double
        let realTimeFactor: Double?
        let packedFrameCount: Int
        let playbackFrameCount: Int
        let playbackAssignmentsDuringFramePacking: Int
        let cancelAfterPackedFrame: Int?
        let cancelAcknowledgementMS: Double?
        let cancelToJobSettledMS: Double?
        let thermalStart: Int
        let thermalEnd: Int
    }

    private struct Report: Encodable {
        let sourceSHA256: String
        let frameIndexSHA256: String
        let sourceWidth: Int
        let sourceHeight: Int
        let sourceFrames: Int
        let spatialSampleIndex: Int
        let spatialSamplesPerExport: Int
        let backend: String
        let displayPresentationMeasured: Bool
        let failureCount: Int
        let exportedLockRegionMaxChannelDelta: Float
        let exportedOutsideRegionMaxChannelDelta: Float
        let previews: [String: PreviewSeries]
        let exports: [String: [ExportRun]]
    }

    private struct ContinuousReport: Encodable {
        let sourceSHA256: String
        let sourceWidth: Int
        let sourceHeight: Int
        let sourceFrames: Int
        let frameIndexSHA256: String
        let recipeSHA256: String
        let maskManifestSHA256: [String]
        let trackingChunkStartsPerLayer: [[Int]]
        let activeLayerCountPerSourceFrame: [Int]
        let modelAssignmentSamples: [Int]
        let modelAssignments: [PreviewSample]
        let trackingProxyLumaSHA256: String?
        let trackingAndReviewSeconds: Double
        let displayPresentationMeasured = false
        let exports: [ExportRun]
    }

    private struct TimedExport: Encodable {
        let name: String
        let completedSeconds: Double
        let export: ExportRun
    }

    private struct SoakReport: Encodable {
        let sourceSHA256: String
        let frameIndexSHA256: String
        let recipeSHA256: String
        let maskManifestSHA256: [String]
        let activeLayerCountPerSourceFrame: [Int]
        let minimumSeconds: Double
        let elapsedSeconds: Double
        let warmup: ExportRun
        let exports: [TimedExport]
    }

    static func run(mode: Mode = .timing) -> Never {
        let args = ProcessInfo.processInfo.arguments
        Task {
            do {
                let minute = mode == .timing && args.count == 6 && args[4] == UHDWorkload.minute.rawValue
                let workload = minute ? .minute : (mode == .timing && args.count == 5 ? UHDWorkload(rawValue: args[4]) : nil)
                let proxyURL = minute ? URL(fileURLWithPath: args[5]) : nil
                let soak = mode == .timing && args.count == 6 && args[4] == "--soak-uhd"
                guard args.count == 4 || (workload != nil && workload != .minute) || minute || soak else {
                    throw ContractError.invalid("Supply a source and an empty output folder. Spatial options are --continuous-uhd, --extended-uhd, --minute-uhd LUMA or --soak-uhd LIBRARY.")
                }
                let root = URL(fileURLWithPath: args[3], isDirectory: true)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                guard try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else {
                    throw ContractError.invalid("The benchmark output folder must be empty.")
                }
                let input = URL(fileURLWithPath: args[2])
                let fixtureDirectory = root.appendingPathComponent("Fixture", isDirectory: true)
                try FileManager.default.createDirectory(at: fixtureDirectory, withIntermediateDirectories: false)
                let fixture = fixtureDirectory.appendingPathComponent(input.lastPathComponent)
                try FileManager.default.copyItem(at: input, to: fixture)
                if soak {
                    let prepared = URL(fileURLWithPath: args[5], isDirectory: true)
                    try await verifyThermalSoak(fixture, root: root, prepared: prepared)
                    exit(EXIT_SUCCESS)
                }
                if mode == .cache {
                    // Seed a valid padding box so a replacement can retain the exact byte length and track.
                    let handle = try FileHandle(forWritingTo: fixture)
                    defer { try? handle.close() }
                    _ = try handle.seekToEnd()
                    try handle.write(contentsOf: Data([0, 0, 0, 9, 102, 114, 101, 101, 0]))
                }
                guard let report = try await exercise(fixture, root: root, mode: mode, workload: workload, proxyURL: proxyURL) else {
                    if mode == .cache {
                        print("Verified preview cache isolation, linked source recovery controls, and exact saved spatial replay.")
                    }
                    exit(EXIT_SUCCESS)
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(report).write(to: root.appendingPathComponent("report.json"), options: .atomic)
                guard report.failureCount == 0 else {
                    throw ContractError.invalid("Repeated locked drafts must reuse the exact sample after an initial miss.")
                }
                print("Verified spatial viewport completion and frozen ProRes jobs; report \(root.appendingPathComponent("report.json").path)")
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data(("Spatial video benchmark failed: " + error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.current.run()
        fatalError("Spatial video benchmark run loop exited.")
    }

    private static func exercise(_ url: URL, root: URL, mode: Mode, workload: UHDWorkload?, proxyURL: URL?) async throws -> Report? {
        let source = try await VideoMedia.inspect(url)
        let samples = source.frameIndex.samples
        if let workload {
            let frameDuration = try RationalTime(ticks: 1, timescale: 24)
            guard source.orientation == 1, source.orientedWidth == 3840, source.orientedHeight == 2160,
                  samples.count == workload.frameCount, samples.allSatisfy({ $0.duration == frameDuration }) else {
                throw ContractError.invalid("Use the \(workload.frameCount)-frame UHD/24 moving-region fixture.")
            }
        } else if source.orientedWidth != 1600 || source.orientedHeight != 960 || samples.count != 6 {
            throw ContractError.invalid("Use the 1600 × 960 six-frame spatial verification fixture.")
        }
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let app = Studio(root: library)
        guard let state = app.coordinator, app.renderBackend == .metal else {
            throw ContractError.invalid("The spatial benchmark requires the native Metal workflow.")
        }
        app.createProject("Spatial performance fixture")
        guard let project = app.project else { throw ContractError.invalid("Benchmark project could not be created.") }
        let range = source.frameIndex.coverage
        let index = try CanonicalJSON.encode(source.frameIndex)
        let inputs = try VideoAssetInput(url: url, width: source.orientedWidth, height: source.orientedHeight,
            sourceStart: RationalTime(range.start), sourceEnd: RationalTime(range.end), frameIndex: index,
            codec: source.codec, bitDepth: source.bitDepth, orientation: source.orientation,
            expectedSourceDigest: source.sha256, expectedByteLength: source.byteLength)
        let original = RecipeV1(sourceAssetID: inputs.id, clipInstanceID: inputs.clipID, inputProfileID: .rec709)
        _ = try state.importVideo(projectID: project.id, expectedRevision: project.revision, asset: inputs, recipe: original)
        try app.refreshProject(choose: inputs.clipID)
        let video = VideoStudio(studio: app)
        defer { video.close() }
        video.reopenSelected()
        try await wait("open a matching preview", video: video) {
            video.operation == nil && video.image != nil && !video.preparingPreview && !video.showingPreviousPreview
        }
        if let workload {
            let proxies = try proxyURL.map(MinuteTrackingProxies.init)
            try await verifyContinuousUHD(video, state: state, source: source, root: root,
                                         index: index, original: original, workload: workload, trackingProxies: proxies,
                                         sourceRange: try RationalRange(start: RationalTime(range.start), end: RationalTime(range.end)))
            return nil
        }
        let target = 1
        _ = try await measurePreview(video, sample: target) { video.seek(target) }
        guard let frame = video.manualMaskFrame else { throw ContractError.invalid("The exact mask frame is unavailable.") }
        let layers = try approveLayers(state, projectID: project.id, frame: frame, source: source)
        try app.refreshProject(choose: inputs.clipID)
        if mode == .timing { _ = try await NativeCapabilities.current() }

        guard let originalGrade = app.clip?.workingGradeID else {
            throw ContractError.invalid("The initial saved grade is missing.")
        }
        var localRecipe = original
        localRecipe.localLayers = layers
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
            clipID: inputs.clipID, baseGradeID: originalGrade, recipe: localRecipe, label: "Four approved benchmark layers")
        try app.refreshProject(choose: inputs.clipID)
        let localFirst = try await measurePreview(video, sample: target) { video.synchronizeGrade() }
        if mode == .cache {
            try await verifyPreviewCacheClear(video, sample: target)
            try await verifyChangedLinkedPreview(video, sample: target, fixture: url)
        }
        let local = mode == .timing ? try await measureDrafts(video, first: localFirst, sample: target) : nil
        let localExports = mode == .timing ? try await repeatedExports(video, source: source, root: root, name: "local") : []
        guard let baseline = app.clip?.workingGradeID else {
            throw ContractError.invalid("The spatial benchmark baseline is missing.")
        }
        _ = try state.pinAppearance(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
            clipID: inputs.clipID, baseGradeID: baseline, maskTrackID: layers[0].maskTrackID,
            maskRevisionDigest: layers[0].maskRevisionDigest, sourceRange: layers[0].sourceRange,
            baselineGradeVersionID: baseline)
        let pinned = try state.clip(id: inputs.clipID)
        var lockedRecipe = try state.recipe(gradeID: pinned.workingGradeID)
        lockedRecipe.globalOps.exposureEV = -0.25
        _ = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
            clipID: inputs.clipID, baseGradeID: pinned.workingGradeID, recipe: lockedRecipe,
            label: "Darken the frame around the pinned region")
        try app.refreshProject(choose: inputs.clipID)
        let lockedFirst = try await measurePreview(video, sample: target) { video.synchronizeGrade() }
        if mode == .pressure {
            try await verifyPreviewMemoryPressure(video, sample: target, source: source, root: root)
            return nil
        }
        if mode == .cache {
            try await verifyPreviewCacheClear(video, sample: target)
            try await verifyLockedPreviewIsolation(video, sample: target, fixture: url)
            try await verifyReopenedPreview(video, library: library, projectID: project.id, sample: target)
            return nil
        }
        guard let local else { throw ContractError.invalid("The local preview measurements are missing.") }
        let locked = try await measureDrafts(video, first: lockedFirst, sample: target)
        var lockedExports = try await repeatedExports(video, source: source, root: root, name: "locked")
        lockedExports.append(try await export(video, source: source, root: root, name: "locked-playback", mode: "concurrent_playback"))
        lockedExports.append(try await export(video, source: source, root: root, name: "locked-cancel", mode: "cancel_after_progress"))
        let (inside, outside) = try await verifyLockReplay(root, sample: target)
        let lockedReuse = !lockedFirst.reusedProxy && locked.warmed.allSatisfy(\.reusedProxy)
        if lockedReuse { try await verifyLockedPreviewIsolation(video, sample: target, fixture: url) }
        return Report(sourceSHA256: source.sha256, frameIndexSHA256: ContentDigest.sha256(index),
            sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, sourceFrames: samples.count,
            spatialSampleIndex: target, spatialSamplesPerExport: 1, backend: "metal", displayPresentationMeasured: false,
            failureCount: lockedReuse ? 0 : 1, exportedLockRegionMaxChannelDelta: inside, exportedOutsideRegionMaxChannelDelta: outside,
            previews: ["local": local, "locked": locked], exports: ["local": localExports, "locked": lockedExports])
    }

    private static func verifyContinuousUHD(_ video: VideoStudio, state: ProjectCoordinator, source: VideoSource,
                                            root: URL, index: Data, original: RecipeV1, workload: UHDWorkload,
                                            trackingProxies: MinuteTrackingProxies?, sourceRange: RationalRange) async throws {
        let frames = source.frameIndex.samples
        guard let project = video.project, let clip = video.clip, let anchor = video.manualMaskFrame,
              anchor.sampleIndex == 0 else {
            throw ContractError.invalid("The first UHD mask anchor is unavailable.")
        }
        let identityPreview = try imageDigest(video.image)
        let worker = WorkerClient(root: root.appendingPathComponent("WorkerStaging"), appBundle: .main)
        let trackingStart = ContinuousClock.now
        let tracks = try await approveContinuousLayers(state, source: source, project: project,
            clip: clip, anchor: anchor, sourceRange: sourceRange, worker: worker, workload: workload,
            trackingProxies: trackingProxies)
        let trackingAndReviewSeconds = ms(trackingStart, .now) / 1_000
        var recipe = original
        recipe.localLayers = tracks.map(\.layer)
        let stored = try state.commitManualGrade(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
            clipID: clip.id, baseGradeID: clip.workingGradeID, recipe: recipe, label: "Four reviewed moving layers")
        guard let gradeID = stored.gradeID else { throw ContractError.invalid("The UHD spatial grade was not saved.") }

        let plan = try state.freezeLocalGrade(gradeID: gradeID, sourceRange: sourceRange)
        let counts = try frames.map { try plan.samples(at: $0.pts, sampleIndex: $0.sampleIndex).count }
        guard counts.allSatisfy({ $0 == 4 }) else {
            throw ContractError.invalid("Every UHD frame must use four frozen local layers.")
        }
        try video.studio.refreshProject(choose: clip.id)
        let targets = workload.modelSamples
        let assignmentTimeout: Duration = workload == .minute ? .seconds(120) : .seconds(20)
        var assignments = [try await measurePreview(video, sample: 0, timeout: assignmentTimeout) { video.synchronizeGrade() }]
        let gradedPreview = try imageDigest(video.image)
        for target in targets.dropFirst() {
            assignments.append(try await measurePreview(video, sample: target, timeout: assignmentTimeout) { video.seek(target) })
        }
        guard gradedPreview != identityPreview, try imageDigest(video.image) == gradedPreview,
              video.clip?.workingGradeID == gradeID else {
            throw ContractError.invalid("The UHD spatial preview did not replay its saved grade on the same source sample.")
        }

        var exports = try await repeatedExports(video, source: source, root: root, name: "continuous")
        if workload != .minute {
            exports.append(try await export(video, source: source, root: root, name: "continuous-playback",
                mode: "concurrent_playback", playbackTimeout: workload.playbackTimeout))
            exports.append(try await export(video, source: source, root: root, name: "continuous-cancel", mode: "cancel_after_progress"))
        }
        try state.verifyIntegrity()
        let report = try ContinuousReport(sourceSHA256: source.sha256, sourceWidth: source.orientedWidth,
            sourceHeight: source.orientedHeight, sourceFrames: frames.count, frameIndexSHA256: ContentDigest.sha256(index),
            recipeSHA256: ContentDigest.sha256(CanonicalJSON.encode(recipe)),
            maskManifestSHA256: recipe.localLayers.map(\.maskRevisionDigest),
            trackingChunkStartsPerLayer: tracks.map(\.chunkStarts), activeLayerCountPerSourceFrame: counts,
            modelAssignmentSamples: targets, modelAssignments: assignments,
            trackingProxyLumaSHA256: trackingProxies?.digest, trackingAndReviewSeconds: trackingAndReviewSeconds, exports: exports)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: root.appendingPathComponent("continuous-uhd.json"), options: .atomic)
        print("Verified four reviewed moving layers on all \(frames.count) UHD frames and viewport replay. Published \(exports.compactMap(\.outputSHA256).count) frozen ProRes masters.")
    }

    private static func verifyThermalSoak(_ url: URL, root: URL, prepared: URL) async throws {
        let source = try await VideoMedia.inspect(url)
        let frames = source.frameIndex.samples
        let frameDuration = try RationalTime(ticks: 1, timescale: 24)
        guard source.orientation == 1, source.orientedWidth == 3840, source.orientedHeight == 2160,
              frames.count == UHDWorkload.extended.frameCount, frames.allSatisfy({ $0.duration == frameDuration }) else {
            throw ContractError.invalid("Use the verified six-second UHD/24 moving-region fixture.")
        }

        let library = root.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.copyItem(at: prepared, to: library)
        let app = Studio(root: library)
        guard let state = app.coordinator, app.renderBackend == .metal, app.projects.count == 1, app.clips.count == 1,
              let project = app.project, let clip = app.clip, let asset = app.asset, let recipe = app.recipe,
              asset.sha256 == source.sha256, recipe.localLayers.count == 4 else {
            throw ContractError.invalid("Use the matching verified library with one saved four-layer grade and Metal available.")
        }
        let range = source.frameIndex.coverage
        let sourceRange = try RationalRange(start: RationalTime(range.start), end: RationalTime(range.end))
        let plan = try state.freezeLocalGrade(gradeID: clip.workingGradeID, sourceRange: sourceRange)
        let counts = try frames.map { try plan.samples(at: $0.pts, sampleIndex: $0.sampleIndex).count }
        guard counts.allSatisfy({ $0 == 4 }) else {
            throw ContractError.invalid("The sustained run requires four active reviewed layers in each source frame.")
        }
        _ = try state.relinkAsset(projectID: project.id, expectedRevision: project.revision, assetID: asset.id, url: url)
        try app.refreshProject(choose: clip.id)
        let video = VideoStudio(studio: app)
        defer { video.close() }
        video.reopenSelected()
        try await wait("open the reviewed spatial grade", video: video) {
            video.operation == nil && video.image != nil && !video.preparingPreview && !video.showingPreviousPreview
        }

        let warmup = try await export(video, source: source, root: root, name: "soak-warmup", mode: "soak_warmup")
        let minimumSeconds = 900.0
        let start = ContinuousClock.now
        var exports: [TimedExport] = []
        repeat {
            let name = "soak-\(exports.count + 1)"
            let run = try await export(video, source: source, root: root, name: name, mode: "sustained_spatial")
            let elapsed = ms(start, .now) / 1_000
            exports.append(TimedExport(name: name + ".mov", completedSeconds: elapsed, export: run))
            let line = "\(name) at \(elapsed) s, export \(run.totalMS) ms, thermal \(run.thermalStart) to \(run.thermalEnd)\n"
            FileHandle.standardOutput.write(Data(line.utf8))
        } while (exports.last?.completedSeconds ?? 0) < minimumSeconds || exports.count < 3
        guard let elapsed = exports.last?.completedSeconds else { throw ContractError.invalid("No sustained exports completed.") }
        try state.verifyIntegrity()
        let report = try SoakReport(sourceSHA256: source.sha256,
            frameIndexSHA256: ContentDigest.sha256(CanonicalJSON.encode(source.frameIndex)),
            recipeSHA256: ContentDigest.sha256(CanonicalJSON.encode(recipe)),
            maskManifestSHA256: recipe.localLayers.map(\.maskRevisionDigest), activeLayerCountPerSourceFrame: counts,
            minimumSeconds: minimumSeconds, elapsedSeconds: elapsed, warmup: warmup, exports: exports)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: root.appendingPathComponent("thermal-soak.json"), options: .atomic)
    }

    private static func approveContinuousLayers(
        _ state: ProjectCoordinator, source: VideoSource, project: ProjectRecord, clip: ClipRecord,
        anchor: ManualMaskFrame, sourceRange: RationalRange, worker: WorkerClient, workload: UHDWorkload,
        trackingProxies: MinuteTrackingProxies?
    ) async throws -> [(layer: LocalLayerV1, chunkStarts: [Int])] {
        // The fixture places four textured rectangles on these exact source-pixel centers.
        let centers = [(600.0, 500.0), (3240.0, 500.0), (620.0, 1660.0), (3220.0, 1660.0)]
        let exposures = [0.5, -0.5, 0.75, -0.75]
        let viewport = MaskViewRect(x: 0, y: 0, width: 3840, height: 2160)
        var tracks: [(layer: LocalLayerV1, chunkStarts: [Int])] = []
        for (index, center) in centers.enumerated() {
            let (x, y) = center
            let box = try ManualMaskEdit(operation: .add, shape: .box(
                from: MaskPoint(x: (x - 272) / 3840, y: (y - 192) / 2160),
                to: MaskPoint(x: (x + 272) / 3840, y: (y + 192) / 2160)))
            let label = "Moving region \(index + 1)"
            _ = try state.saveManualMask(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                frame: anchor, label: label, edits: [box], viewport: viewport, previewSourceURL: source.url)
            guard let seed = try state.manualMasks(projectID: project.id, frame: anchor).first(where: { $0.label == label }) else {
                throw ContractError.invalid("Missing UHD seed for \(label).")
            }
            _ = try state.reviewMaskRevision(projectID: project.id, expectedRevision: state.project(id: project.id).revision,
                frame: anchor, regionID: seed.id, priorManifestDigest: seed.manifestDigest,
                sourceRange: seed.sourceRange, previewSourceURL: source.url)
            guard let reviewedSeed = try state.manualMasks(projectID: project.id, frame: anchor)
                .first(where: { $0.id == seed.id && $0.reviewState == .approved }) else {
                throw ContractError.invalid("Missing reviewed UHD seed for \(label).")
            }
            let request = VideoMaskTracking.Request(projectID: project.id,
                expectedRevision: try state.project(id: project.id).revision, clip: clip, anchor: anchor, regionID: seed.id,
                priorManifestDigest: reviewedSeed.manifestDigest, sourceRange: sourceRange, revisionID: UUIDv7.make())
            let chunks: [SavedTrackedMask]
            if let trackingProxies {
                chunks = try await trackMinuteFixture(request, state: state, worker: worker,
                    proxies: trackingProxies, label: label, limit: workload.chunkFrameLimit)
            } else {
                chunks = try await VideoMaskTracking.run(request, state: state, worker: worker,
                    chunkFrameLimit: workload.chunkFrameLimit)
            }
            let reviewed = try approveContinuousChunks(chunks, state: state, request: request, source: source)
            guard reviewed.chunkStarts == workload.expectedChunkStarts else {
                throw ContractError.invalid("Unexpected tracking chunk boundaries for \(label).")
            }
            guard let approved = try state.trackedMasks(projectID: project.id, frame: anchor)
                .first(where: { $0.id == reviewed.revisionID }), approved.frameRange == 0..<source.frameIndex.samples.count,
                approved.isAssembly == (chunks.count > 1), approved.sourceRange == sourceRange,
                approved.bundle.samples.allSatisfy({ $0.visibility == .visible }),
                Set(approved.bundle.samples.map(\.maskBlobSHA256)).count > 1 else {
                throw ContractError.invalid("Expected reviewed visible moving coverage on every frame for \(label).")
            }
            let layer = LocalLayerV1(id: UUIDv7.make(), maskTrackID: approved.bundle.maskTrackID,
                maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange, opacity: 0.75,
                ops: OpsV1(exposureEV: exposures[index], saturation: 1.15))
            tracks.append((layer, reviewed.chunkStarts))
            if workload == .minute {
                FileHandle.standardOutput.write(Data("Approved \(label) across \(chunks.count) chunks.\n".utf8))
            }
        }
        return tracks
    }

    private static func trackMinuteFixture(_ request: VideoMaskTracking.Request, state: ProjectCoordinator,
                                           worker: WorkerClient, proxies: MinuteTrackingProxies, label: String,
                                           limit: Int) async throws -> [SavedTrackedMask] {
        let store = VideoMaskTracking.TrackingStore(state: state)
        let task = Task.detached(priority: .userInitiated) {
            try await AnalysisWorkflow(state: store.state, worker: worker).trackMaskRange(projectID: request.projectID,
                expectedRevision: request.expectedRevision, clipID: request.clip.id, regionID: request.regionID,
                approvedAnchorDigest: request.priorManifestDigest, revisionID: request.revisionID,
                sourceRange: request.sourceRange, chunkFrameLimit: limit) { frames, _, raster in
                    try Task.checkCancellation()
                    guard raster == proxies.raster else { throw MaskBundleError.sourceMismatch }
                    let line = "Tracking \(label), source samples \(frames.lowerBound)..<\(frames.upperBound).\n"
                    FileHandle.standardOutput.write(Data(line.utf8))
                    return frames.map { proxies.frames[$0 % proxies.frames.count] }
                }
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func approveContinuousChunks(
        _ chunks: [SavedTrackedMask], state: ProjectCoordinator, request: VideoMaskTracking.Request, source: VideoSource
    ) throws -> (revisionID: UUID, chunkStarts: [Int]) {
        let anchor = request.anchor
        var approved: [(id: UUID, start: Int)] = []
        for chunk in chunks {
            let proposed = try MaskBundle.decode(state.artifact(digest: chunk.manifestDigest))
            guard let first = proposed.samples.first else { throw MaskBundleError.invalidReview }
            let firstFrame = ManualMaskFrame(clipID: anchor.clipID, mappingID: anchor.mappingID, sourceAssetID: anchor.sourceAssetID,
                sourceMediaDigest: anchor.sourceMediaDigest, frameIndexDigest: anchor.frameIndexDigest,
                orientation: anchor.orientation, orientedWidth: anchor.orientedWidth, orientedHeight: anchor.orientedHeight,
                sampleIndex: first.sampleIndex, pts: first.pts)
            let review = try state.reviewMaskRevision(projectID: request.projectID, expectedRevision: request.expectedRevision,
                frame: firstFrame, regionID: request.regionID, priorManifestDigest: chunk.manifestDigest,
                sourceRange: chunk.sourceRange, previewSourceURL: source.url)
            guard let revisionID = review.maskRevisionID else { throw MaskBundleError.reviewRequired }
            approved.append((revisionID, first.sampleIndex))
        }
        guard let first = approved.first else { throw MaskBundleError.reviewRequired }
        let chunkStarts = approved.map(\.start)
        guard approved.count > 1 else { return (first.id, chunkStarts) }
        let revisions = try state.trackedMasks(projectID: request.projectID, frame: anchor)
        let digests = try approved.map { review in
            guard let revision = revisions.first(where: { $0.id == review.id }) else { throw MaskBundleError.reviewRequired }
            return revision.manifestDigest
        }
        let assembly = try state.assembleApprovedMaskChunks(projectID: request.projectID,
            expectedRevision: request.expectedRevision, frame: anchor, regionID: request.regionID,
            manifestDigests: digests, previewSourceURL: source.url)
        guard let revisionID = assembly.maskRevisionID else { throw MaskBundleError.reviewRequired }
        return (revisionID, chunkStarts)
    }

    private static func approveLayers(
        _ state: ProjectCoordinator, projectID: UUID, frame: ManualMaskFrame, source: VideoSource
    ) throws -> [LocalLayerV1] {
        let viewport = MaskViewRect(x: 0, y: 0, width: 400, height: 240)
        var layers: [LocalLayerV1] = []
        for i in 0..<4 {
            let x = 0.125 + (i.isMultiple(of: 2) ? 0 : 0.5)
            let y = 0.125 + (i < 2 ? 0 : 0.5)
            let box = try ManualMaskEdit(operation: .add, shape: .box(from: MaskPoint(x: x, y: y),
                to: MaskPoint(x: x + 0.25, y: y + 0.25)))
            let label = "Spatial region \(i + 1)"
            _ = try state.saveManualMask(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
                frame: frame, label: label, edits: [box], viewport: viewport, previewSourceURL: source.url)
            guard let proposed = try state.manualMasks(projectID: projectID, frame: frame).first(where: { $0.label == label }) else {
                throw ContractError.invalid("The benchmark mask proposal is missing.")
            }
            _ = try state.reviewMaskRevision(projectID: projectID, expectedRevision: state.project(id: projectID).revision,
                frame: frame, regionID: proposed.id, priorManifestDigest: proposed.manifestDigest,
                sourceRange: proposed.sourceRange, previewSourceURL: source.url)
            guard let approved = try state.manualMasks(projectID: projectID, frame: frame).first(where: { $0.id == proposed.id }),
                  approved.reviewState == .approved else {
                throw ContractError.invalid("The benchmark mask review is missing.")
            }
            let manifest = try MaskBundle.decode(state.artifact(digest: approved.manifestDigest))
            let ops = OpsV1(exposureEV: 0.25 * Double(i + 1), saturation: 1.15)
            layers.append(LocalLayerV1(id: UUIDv7.make(), maskTrackID: manifest.maskTrackID,
                maskRevisionDigest: approved.manifestDigest, sourceRange: approved.sourceRange, opacity: 0.75, ops: ops))
        }
        return layers
    }

    private static func measurePreview(
        _ video: VideoStudio, sample: Int, line: UInt = #line, timeout: Duration = .seconds(20), request: () throws -> Void
    ) async throws -> PreviewSample {
        var received: (UUID, Int, PreviewRenderTiming, ContinuousClock.Instant)?
        video.observePreview = { received = ($0, $1, $2, $3) }
        defer { video.observePreview = nil }
        let previous = video.focusGeneration
        let start = ContinuousClock.now
        try request()
        let requested = video.focusGeneration
        guard requested != previous else {
            throw ContractError.invalid("Preview request at line \(line) did not start for sample \(sample + 1).")
        }
        try await wait("assign preview requested at line \(line) for sample \(sample + 1)", video: video, timeout: timeout) { received != nil }
        guard let (generation, assignedSample, timing, assigned) = received,
              generation == requested, assignedSample == sample, video.sample == sample,
              timing.sourceReady >= start, timing.imageReady >= timing.sourceReady, assigned >= timing.imageReady else {
            throw ContractError.invalid("The viewport trace disagrees with the requested preview.")
        }
        return PreviewSample(requestToSourceReadyMS: ms(start, timing.sourceReady),
            sourceReadyToImageReadyMS: ms(timing.sourceReady, timing.imageReady),
            imageReadyToViewportAssignmentMS: ms(timing.imageReady, assigned),
            requestToImageReadyMS: ms(start, timing.imageReady),
            requestToViewportAssignmentMS: ms(start, assigned), reusedProxy: timing.reusedProxy)
    }

    private static func measureDrafts(
        _ video: VideoStudio, first: PreviewSample, sample: Int
    ) async throws -> PreviewSeries {
        guard let recipe = video.recipe else { throw ContractError.invalid("The measured recipe is missing.") }
        let gradeID = video.clip?.workingGradeID
        let expectedOriginal = try imageDigest(video.sourceFrameImage)
        var expectedPixels: [Bool: String] = [:]
        var warm: [PreviewSample] = []
        for request in 0..<120 {
            let bright = request.isMultiple(of: 2)
            let timing = try await measurePreview(video, sample: sample) {
                video.previewDraft(exposure: bright ? 0.5 : -0.5)
            }
            guard (!recipe.appearanceLocks.isEmpty || timing.reusedProxy), let image = video.image,
                  image.width == 1280, image.height == 768 else {
                throw ContractError.invalid("The requested spatial workload used the wrong preview route or dimensions.")
            }
            if request < 2 || request == 118 || request == 119 {
                guard try imageDigest(video.sourceFrameImage) == expectedOriginal else {
                    throw ContractError.invalid("A draft changed the original viewport pixels.")
                }
                let digest = try imageDigest(image)
                if let expected = expectedPixels[bright], digest != expected {
                    throw ContractError.invalid("Repeating a draft returned different pixels.")
                }
                expectedPixels[bright] = digest
            }
            if request >= 20 { warm.append(timing) }
        }
        guard let bright = expectedPixels[true], let dark = expectedPixels[false],
              bright != dark, video.clip?.workingGradeID == gradeID else {
            throw ContractError.invalid("The measured drafts have identical pixels or changed the saved grade.")
        }
        _ = try await measurePreview(video, sample: sample) {
            if video.hasDraftControls { video.discardControlDraft() }
            else { video.seek(sample) }
        }
        return PreviewSeries(recipeSHA256: ContentDigest.sha256(try CanonicalJSON.encode(recipe)),
            maskManifestSHA256: recipe.localLayers.map(\.maskRevisionDigest), proxyWidth: 1280, proxyHeight: 768,
            firstActiveRequest: first, warmupCount: 20, warmed: warm, originalSHA256: expectedOriginal,
            brighterGradeSHA256: bright, darkerGradeSHA256: dark)
    }

    private static func verifyPreviewCacheClear(_ video: VideoStudio, sample: Int) async throws {
        let hit = try await measurePreview(video, sample: sample) { video.seek(sample) }
        guard hit.reusedProxy, video.previewCacheBufferBytes > 0 else {
            throw ContractError.invalid("The identical preview did not reuse its decoded input before clearing.")
        }
        let expectedGrade = try imageDigest(video.image)
        let expectedOriginal = try imageDigest(video.sourceFrameImage)
        video.clearPreviewCache()
        guard video.previewCacheBufferBytes == 0, !video.showingPreviousPreview,
              try imageDigest(video.image) == expectedGrade,
              try imageDigest(video.sourceFrameImage) == expectedOriginal else {
            throw ContractError.invalid("Clearing the cache changed the currently displayed preview.")
        }
        let miss = try await measurePreview(video, sample: sample) { video.seek(sample) }
        guard !miss.reusedProxy, try imageDigest(video.image) == expectedGrade,
              try imageDigest(video.sourceFrameImage) == expectedOriginal else {
            throw ContractError.invalid("The cleared preview reused its decoded input or rendered different pixels.")
        }

        // Both actions run on the main actor, so the request is queued under the old cache generation.
        let queued = try await measurePreview(video, sample: sample) {
            video.seek(sample)
            video.clearPreviewCache()
        }
        guard !queued.reusedProxy, video.previewCacheBufferBytes == 0,
              try imageDigest(video.image) == expectedGrade else {
            throw ContractError.invalid("A request queued before clear reused or restored evicted preview data.")
        }
        let afterQueued = try await measurePreview(video, sample: sample) { video.seek(sample) }
        guard !afterQueued.reusedProxy else {
            throw ContractError.invalid("A request queued before clear warmed the new cache.")
        }

        video.clearPreviewCache()
        var clearedDuringDecode = false
        video.observePreviewDecoded = { [weak video] in
            clearedDuringDecode = true
            video?.clearPreviewCache()
        }
        defer { video.observePreviewDecoded = nil }
        let decoding = try await measurePreview(video, sample: sample) { video.seek(sample) }
        video.observePreviewDecoded = nil
        guard clearedDuringDecode, !decoding.reusedProxy, video.previewCacheBufferBytes == 0,
              try imageDigest(video.image) == expectedGrade else {
            throw ContractError.invalid("A preview in flight during clear restored evicted data or changed pixels.")
        }
        let afterDecode = try await measurePreview(video, sample: sample) { video.seek(sample) }
        guard !afterDecode.reusedProxy else {
            throw ContractError.invalid("A preview in flight during clear warmed the new cache.")
        }
    }

    private static func verifyPreviewMemoryPressure(
        _ video: VideoStudio, sample: Int, source: VideoSource, root: URL
    ) async throws {
        guard let state = video.studio.coordinator, let gradeID = video.clip?.workingGradeID else {
            throw ContractError.invalid("The memory pressure check requires a saved spatial grade.")
        }
        let normalPixels = try imageDigest(video.image)
        let normalExport = try await export(video, source: source, root: root, name: "pressure-normal", mode: "normal_preview")
        let originalCuts = video.cuts
        _ = try await measurePreview(video, sample: sample) { video.setSourceInspection(true) }
        guard video.displayedSourcePixels else {
            throw ContractError.invalid("The full-size inspection did not arrive before memory pressure.")
        }

        video.analyze()
        guard let analysis = video.operation, let ticket = video.operationJob, ticket.method == "analysis.shots" else {
            throw ContractError.invalid("The optional shot detector did not reserve an operation.")
        }
        let reduced = try await measurePreview(video, sample: sample) { video.updatePreviewMemoryPressure(true) }
        await analysis.value
        guard video.reducesPreviewForMemoryPressure, !video.inspectSourcePixels, !video.displayedSourcePixels,
              !reduced.reusedProxy, video.previewCacheBufferBytes == 0,
              video.image?.width == 640, video.image?.height == 384,
              video.sourceFrameImage?.width == 640, video.sourceFrameImage?.height == 384,
              video.clip?.workingGradeID == gradeID, video.cuts == originalCuts, try state.jobState(ticket) == .cancelled else {
            throw ContractError.invalid("Memory pressure did not shed full-size inputs or safely settle optional shot detection.")
        }
        video.setSourceInspection(true)
        video.analyze()
        guard !video.inspectSourcePixels, video.operation == nil else {
            throw ContractError.invalid("Full-size inspection or optional shot detection started during memory pressure.")
        }
        let pressuredExport = try await export(video, source: source, root: root, name: "pressure-reduced", mode: "reduced_preview")
        guard normalExport.packedFrameCount == pressuredExport.packedFrameCount,
              video.clip?.workingGradeID == gradeID else {
            throw ContractError.invalid("Export or the saved grade changed during memory pressure.")
        }

        var reducedSamples: [Int] = []
        var fullSizePlayback = false
        video.observePlayback = { [weak video] sampleIndex, _ in
            reducedSamples.append(sampleIndex)
            if video?.image?.width != 640 || video?.image?.height != 384 { fullSizePlayback = true }
        }
        defer { video.observePlayback = nil }
        video.play()
        try await wait("finish reduced playback", video: video) { !video.playing }
        guard reducedSamples == Array(sample..<source.frameIndex.samples.count), !fullSizePlayback else {
            throw ContractError.invalid("Reduced playback changed presentation samples or used the normal preview size.")
        }
        _ = try await measurePreview(video, sample: sample) { video.seek(sample) }
        let restored = try await measurePreview(video, sample: sample) { video.updatePreviewMemoryPressure(false) }
        guard !video.reducesPreviewForMemoryPressure, !restored.reusedProxy,
              video.image?.width == 1280, video.image?.height == 768,
              try imageDigest(video.image) == normalPixels, video.clip?.workingGradeID == gradeID else {
            throw ContractError.invalid("Normal preview did not resume with the original spatial grade.")
        }
        print("Memory pressure switched locked preview from 1280 × 768 to 640 × 384, stopped shot detection, and restored identical normal pixels.")
    }

    private static func verifyChangedLinkedPreview(_ video: VideoStudio, sample: Int, fixture: URL) async throws {
        guard let source = video.source, source.url.standardizedFileURL.path == fixture.standardizedFileURL.path else {
            throw ContractError.invalid("The preview must use the disposable linked video.")
        }
        let warm = try await measurePreview(video, sample: sample) { video.seek(sample) }
        guard warm.reusedProxy else { throw ContractError.invalid("The linked proxy cache is not warm.") }
        let expected = try imageDigest(video.image)
        var replacement = try Data(contentsOf: fixture)
        replacement[replacement.count - 1] = 1 // Change only the payload of the MP4 padding box.
        let saved = fixture.appendingPathExtension("original")
        try FileManager.default.moveItem(at: fixture, to: saved)
        defer {
            if FileManager.default.fileExists(atPath: saved.path) {
                try? FileManager.default.removeItem(at: fixture)
                try? FileManager.default.moveItem(at: saved, to: fixture)
            }
        }
        try replacement.write(to: fixture, options: .atomic)
        let inspectedReplacement = try await VideoMedia.inspect(fixture)
        guard inspectedReplacement.sha256 != source.sha256, inspectedReplacement.byteLength == source.byteLength,
              inspectedReplacement.frameIndex == source.frameIndex else {
            throw ContractError.invalid("The changed linked fixture must keep the exact presentation index.")
        }
        try await verifyRejectedSeek(video, expectedPixels: expected, context: "Warm seek") { video.seek(sample) }
        try verifyUnavailableControls(video, sample: sample, expectedPixels: expected)
        video.reopenSelected()
        try await wait("reject a reopen of the changed source", video: video) {
            video.operation == nil || video.issue != nil
        }
        guard video.issue != nil else { throw ContractError.invalid("A reopen accepted the changed source.") }
        video.issue = nil
        try verifyUnavailableControls(video, sample: sample, expectedPixels: expected)
        try FileManager.default.removeItem(at: fixture)
        try FileManager.default.moveItem(at: saved, to: fixture)
        try await verifyRestoredSource(video, sample: sample, expectedPixels: expected)

        let paddingOffset = UInt64(source.byteLength - 1)
        try writePaddingByte(1, to: fixture, offset: paddingOffset)
        video.clearPreviewCache()
        try await verifyRejectedSeek(video, expectedPixels: expected, context: "Cold seek") { video.seek(sample) }
        try writePaddingByte(0, to: fixture, offset: paddingOffset)
        try await verifyRestoredSource(video, sample: sample, expectedPixels: expected)

        try writePaddingByte(1, to: fixture, offset: paddingOffset)
        try await verifyRejectedSeek(video, expectedPixels: expected, context: "Source-pixel inspection") {
            video.setSourceInspection(true)
        }
        try writePaddingByte(0, to: fixture, offset: paddingOffset)
        video.reopenSelected()
        try await wait("reopen the restored source pixels", video: video) {
            video.operation == nil && !video.preparingPreview && !video.showingPreviousPreview
        }
        _ = try await measurePreview(video, sample: sample) { video.setSourceInspection(false) }
        guard try imageDigest(video.image) == expected else {
            throw ContractError.invalid("The restored proxy did not reproduce the saved grade.")
        }

        try writePaddingByte(1, to: fixture, offset: paddingOffset)
        try await verifyRejectedPlayback(video, expectedAssignments: [])
        try writePaddingByte(0, to: fixture, offset: paddingOffset)
        try await verifyRestoredSource(video, sample: sample, expectedPixels: expected)

        var changedDuringPlayback: Result<Void, Error>?
        try await verifyRejectedPlayback(video, expectedAssignments: [sample]) {
            changedDuringPlayback = Result { try writePaddingByte(1, to: fixture, offset: paddingOffset) }
        }
        guard let changedDuringPlayback else { throw ContractError.invalid("Playback did not reach the first frame.") }
        try changedDuringPlayback.get()
        try writePaddingByte(0, to: fixture, offset: paddingOffset)
        try await verifyRestoredSource(video, sample: sample, expectedPixels: expected)

        video.clearPreviewCache()
        var changedDuringDecode: Result<Void, Error>?
        video.observePreviewDecoded = {
            changedDuringDecode = Result { try writePaddingByte(1, to: fixture, offset: paddingOffset) }
        }
        defer { video.observePreviewDecoded = nil }
        try await verifyRejectedSeek(video, expectedPixels: expected, context: "Seek changed during decode") {
            video.seek(sample)
        }
        guard let changedDuringDecode else { throw ContractError.invalid("The seek did not reach the decoded frame.") }
        try changedDuringDecode.get()
        video.observePreviewDecoded = nil
        try writePaddingByte(0, to: fixture, offset: paddingOffset)
        try await verifyRestoredSource(video, sample: sample, expectedPixels: expected)

        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)],
                                              ofItemAtPath: fixture.path)
        for _ in 0..<2 {
            let restored = try await measurePreview(video, sample: sample) { video.seek(sample) }
            guard !restored.reusedProxy, try imageDigest(video.image) == expected else {
                throw ContractError.invalid("A metadata-only source change did not cold-decode the original pixels.")
            }
        }
        try await verifyMetadataChangeDuringDecode(video, sample: sample, fixture: fixture, expectedPixels: expected)
        video.reopenSelected()
        try await wait("reinspect the source after the metadata-only change", video: video) {
            video.operation == nil && !video.preparingPreview && !video.showingPreviousPreview
        }
        _ = try await measurePreview(video, sample: sample) { video.seek(sample) }
    }

    private static func verifyMetadataChangeDuringDecode(
        _ video: VideoStudio, sample: Int, fixture: URL, expectedPixels: String
    ) async throws {
        video.clearPreviewCache()
        defer { video.observePreviewDecoded = nil }
        var decodes = 0
        var metadataChange: Result<Void, Error>?
        video.observePreviewDecoded = {
            decodes += 1
            if decodes == 1 {
                metadataChange = Result {
                    try FileManager.default.setAttributes(
                        [.modificationDate: Date(timeIntervalSince1970: 999_999_999)], ofItemAtPath: fixture.path)
                }
            }
        }
        let preview = try await measurePreview(video, sample: sample) { video.seek(sample) }
        try metadataChange?.get()
        guard decodes == 2, !preview.reusedProxy, video.canUseSource,
              try imageDigest(video.image) == expectedPixels else {
            throw ContractError.invalid("A metadata change during decode did not discard and verify the frame again.")
        }
    }

    private static func verifyUnavailableControls(_ video: VideoStudio, sample: Int, expectedPixels: String) throws {
        guard video.issue == nil, video.canLocateOriginal, !video.canUseSource, !video.canExportVideo,
              video.manualMaskFrame == nil, video.showingPreviousPreview else {
            throw ContractError.invalid("Dismissing the source-change alert did not leave the recovery controls available.")
        }
        video.play()
        guard !video.playing else {
            video.stop()
            throw ContractError.invalid("Dismissing the source-change alert re-enabled playback without a verified source.")
        }
        video.seek(sample + 1)
        video.setSourceInspection(true)
        guard video.sample == sample, !video.inspectSourcePixels, !video.preparingPreview else {
            throw ContractError.invalid("Unavailable media could still be sought or inspected.")
        }

        let savedGrade = video.clip?.workingGradeID
        let savedExposure = video.exposure
        video.previewDraft(exposure: savedExposure + 0.25)
        guard video.hasDraftControls, !video.preparingPreview, video.exposure == savedExposure + 0.25 else {
            throw ContractError.invalid("Source recovery prevented manual draft adjustments.")
        }
        video.applyGrade()
        guard video.issue == nil, video.clip?.workingGradeID != savedGrade, !video.hasDraftControls else {
            throw ContractError.invalid("The manual grade could not be saved while the video source was unavailable.")
        }
        video.studio.history(redo: false)
        video.synchronizeGrade()
        guard video.clip?.workingGradeID == savedGrade, video.exposure == savedExposure,
              video.canLocateOriginal, try imageDigest(video.image) == expectedPixels else {
            throw ContractError.invalid("Manual grading changed the retained preview, recovery action or undo behavior.")
        }
    }

    private static func verifyRestoredSource(_ video: VideoStudio, sample: Int, expectedPixels: String) async throws {
        video.reopenSelected()
        try await wait("reopen the restored linked source", video: video) {
            video.operation == nil && !video.preparingPreview && !video.showingPreviousPreview
        }
        guard video.sample == sample, !video.canLocateOriginal, video.canUseSource, video.canExportVideo,
              video.readyForMaskDrawing, try imageDigest(video.image) == expectedPixels else {
            throw ContractError.invalid("The verified source did not restore the controls and exact saved preview.")
        }
    }

    private static func writePaddingByte(_ byte: UInt8, to fixture: URL, offset: UInt64) throws {
        let handle = try FileHandle(forWritingTo: fixture)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        try handle.write(contentsOf: Data([byte]))
    }

    private static func verifyRejectedSeek(_ video: VideoStudio, expectedPixels: String, context: String,
                                           request: () -> Void) async throws {
        var assigned = false
        video.observePreview = { _, _, _, _ in assigned = true }
        defer { video.observePreview = nil }
        request()
        try await wait("settle the changed source preview", video: video) { !video.preparingPreview }
        guard video.issue == VideoMediaError.sourceChanged.localizedDescription, !assigned, video.showingPreviousPreview,
              try imageDigest(video.image) == expectedPixels else {
            throw ContractError.invalid("\(context) accepted changed linked source bytes.")
        }
        video.issue = nil
    }

    private static func verifyRejectedPlayback(_ video: VideoStudio, expectedAssignments: [Int],
                                               afterFirstFrame: @escaping () -> Void = {}) async throws {
        var assigned: [Int] = []
        video.observePlayback = { sample, _ in
            assigned.append(sample)
            if assigned.count == 1 { afterFirstFrame() }
        }
        defer { video.observePlayback = nil }
        video.play()
        try await wait("stop playback of the changed source", video: video) { !video.playing || video.issue != nil }
        guard video.issue == VideoMediaError.sourceChanged.localizedDescription, assigned == expectedAssignments,
              video.showingPreviousPreview else {
            throw ContractError.invalid("Playback assigned a frame after its linked source changed.")
        }
        video.issue = nil
        try await wait("settle playback of the changed source", video: video) { !video.playing }
    }

    private static func verifyReopenedPreview(_ video: VideoStudio, library: URL, projectID: UUID, sample: Int) async throws {
        guard let gradeID = video.clip?.workingGradeID, let state = video.studio.coordinator else {
            throw ContractError.invalid("The saved preview grade is missing.")
        }
        let expectedPixels = try imageDigest(video.image)
        let expectedRecipe = try state.grade(id: gradeID).recipeDigest
        let dependencies = try state.previewLocalGrade(gradeID: gradeID).dependencyDigests
        let sourceDigest = video.source?.sha256
        video.clearPreviewCache()
        video.close()

        let reopenedStudio = Studio(root: library)
        reopenedStudio.selectProject(projectID)
        let reopenedVideo = VideoStudio(studio: reopenedStudio)
        defer { reopenedVideo.close() }
        reopenedVideo.reopenSelected()
        try await wait("reopen the cleared project", video: reopenedVideo) {
            reopenedVideo.operation == nil && reopenedVideo.image != nil && !reopenedVideo.preparingPreview
        }
        let cold = try await measurePreview(reopenedVideo, sample: sample) { reopenedVideo.seek(sample) }
        guard let reopenedState = reopenedStudio.coordinator, reopenedVideo.clip?.workingGradeID == gradeID,
              reopenedVideo.source?.sha256 == sourceDigest, !cold.reusedProxy,
              try reopenedState.grade(id: gradeID).recipeDigest == expectedRecipe,
              try reopenedState.previewLocalGrade(gradeID: gradeID).dependencyDigests == dependencies,
              try imageDigest(reopenedVideo.image) == expectedPixels else {
            throw ContractError.invalid("The cleared project did not reproduce its saved grade, dependencies and pixels.")
        }
    }

    private static func verifyLockedPreviewIsolation(_ video: VideoStudio, sample: Int, fixture: URL) async throws {
        _ = try await measurePreview(video, sample: sample) { video.seek(sample) }
        let expected = try imageDigest(video.image)
        let adjacent = try await measurePreview(video, sample: sample + 1) { video.seek(sample + 1) }
        let returned = try await measurePreview(video, sample: sample) { video.seek(sample) }
        guard !adjacent.reusedProxy, !returned.reusedProxy, try imageDigest(video.image) == expected else {
            throw ContractError.invalid("A locked preview reused input across exact samples or changed on replay.")
        }

        let inspection = try await measurePreview(video, sample: sample) { video.setSourceInspection(true) }
        guard !inspection.reusedProxy, video.displayedSourcePixels,
              video.image?.width == video.source?.orientedWidth, video.image?.height == video.source?.orientedHeight else {
            throw ContractError.invalid("Locked source inspection reused proxy pixels or dimensions.")
        }
        let proxy = try await measurePreview(video, sample: sample) { video.setSourceInspection(false) }
        guard !proxy.reusedProxy, !video.displayedSourcePixels, try imageDigest(video.image) == expected else {
            throw ContractError.invalid("Leaving source inspection restored the wrong locked preview.")
        }

        video.play()
        try await wait("finish isolated playback", video: video) { !video.playing }
        let afterPlayback = try await measurePreview(video, sample: sample) { video.seek(sample) }
        guard !afterPlayback.reusedProxy, try imageDigest(video.image) == expected else {
            throw ContractError.invalid("Playback retained the paused locked input or changed replay pixels.")
        }

        // The benchmark uses a disposable copy. Change its metadata while leaving its pixels intact.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000_001)],
                                              ofItemAtPath: fixture.path)
        let changedFile = try await measurePreview(video, sample: sample) { video.seek(sample) }
        let repeatedChangedFile = try await measurePreview(video, sample: sample) { video.seek(sample) }
        guard !changedFile.reusedProxy, !repeatedChangedFile.reusedProxy, try imageDigest(video.image) == expected else {
            throw ContractError.invalid("A locked preview reused input after its inspected file version changed.")
        }
    }

    private static func imageDigest(_ image: CGImage?) throws -> String {
        guard let data = image?.dataProvider?.data else { throw ContractError.invalid("The preview has no image pixels.") }
        return ContentDigest.sha256(data as Data)
    }

    private static func repeatedExports(
        _ video: VideoStudio, source: VideoSource, root: URL, name: String
    ) async throws -> [ExportRun] {
        var runs: [ExportRun] = []
        for i in 1...3 {
            runs.append(try await export(video, source: source, root: root, name: "\(name)-\(i)",
                mode: i == 1 ? "first_for_recipe" : "warmed_repeat"))
        }
        return runs
    }

    private static func export(
        _ video: VideoStudio, source: VideoSource, root: URL, name: String, mode: String,
        playbackTimeout: Duration = .seconds(20)
    ) async throws -> ExportRun {
        guard let state = video.studio.coordinator, let renderer = video.studio.renderer,
              let project = video.project, let clip = video.clip, let asset = video.studio.asset, let recipe = video.recipe else {
            throw ContractError.invalid("Benchmark export lost its saved recipe or source.")
        }
        let samples = source.frameIndex.samples
        if mode == "concurrent_playback" {
            _ = try await measurePreview(video, sample: 0) { video.seek(0) }
        }
        let start = ContinuousClock.now
        let thermalStart = ProcessInfo.processInfo.thermalState.rawValue
        let preset = VideoEncodePreset.masterProRes422HQ
        let range = source.frameIndex.coverage
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight, review: false)
        let rate = VideoStudio.exactEncoderRate(source)
        let options = VideoEncodeOptions(width: geometry.width, height: geometry.height, range: range, preset: preset,
            preserveAudio: false, expectedFrameRateNumerator: rate.0, expectedFrameRateDenominator: rate.1,
            sourcePixelFormat: source.decoderPixelFormat)
        let binding = OutputBinding(preset: preset.rawValue, outputProfile: .rec709, mediaKind: "video", container: "mov",
            contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight, encodedWidth: geometry.width,
            encodedHeight: geometry.height, alphaPolicy: "opaque", background: nil, imageQuality: nil, video: .object([
                "codec": .string("prores422hq"), "bit_depth": .number(10), "chroma_subsampling": .string("422"),
                "average_bitrate_bps": .null, "gop_frames": .number(1),
                "expected_frame_rate": .object(["numerator": .number(Double(rate.0)), "denominator": .number(Double(rate.1))])
            ]), audio: .null, frameRate: .null,
            platform: .object(["pixel_format": .number(Double(preset.outputPixelFormat)), "colour_tags": .string("BT.709")]),
            sourceRange: try RationalRange(start: RationalTime(range.start), end: RationalTime(range.end)))
        let token = UUIDv7.make()
        let proof = try NativeExportSnapshot.prepare(state: state, project: project, clip: clip, asset: asset,
            recipe: recipe, output: binding, destinationToken: token)
        guard let plan = proof.localGrade, recipe.localLayers.allSatisfy({ plan.dependencyDigests.contains($0.maskRevisionDigest) }) else {
            throw ContractError.invalid("The export snapshot does not retain its reviewed masks.")
        }
        let destination = root.appendingPathComponent(name + ".mov")
        let job = try state.beginVideoExport(projectID: project.id, expectedRevision: project.revision, snapshot: proof.snapshot,
                                             destination: destination, destinationToken: token)
        let stage = try state.reserveVideoStage(job)
        let reserved = ContinuousClock.now
        let trace = PackedFrameTrace()
        var playback: [(Int, ContinuousClock.Instant)] = []
        video.observePlayback = { playback.append(($0, $1)) }
        defer { video.observePlayback = nil }
        video.runReservedVideoExport(source: source, recipe: recipe, renderer: renderer, lut: nil, options: options,
                                     geometry: geometry, job: job, stage: stage, state: state, localGrade: plan,
                                     frameProcessed: { trace.record($0) })
        guard let operation = video.operation else { throw ContractError.invalid("The native export operation did not start.") }
        if mode == "concurrent_playback" { video.play() }
        var cancelFrame: Int?
        var cancellationRequested: ContinuousClock.Instant?
        var cancelAcknowledgementMS: Double?
        if mode == "cancel_after_progress" {
            try await wait("pack the spatially graded export frame", video: video) { trace.frames.count >= 2 }
            cancelFrame = trace.frames.count
            guard let cancelFrame, cancelFrame < samples.count else {
                throw ContractError.invalid("The export finished packing before the cancellation request.")
            }
            let requested = ContinuousClock.now
            cancellationRequested = requested
            video.cancel()
            cancelAcknowledgementMS = ms(requested, .now)
            guard try state.jobState(job) == .cancelRequested else {
                throw ContractError.invalid("The native export did not acknowledge the cancellation request.")
            }
        }
        await operation.value
        let settled = ContinuousClock.now
        let thermalEnd = ProcessInfo.processInfo.thermalState.rawValue
        let packing = trace.frames
        let stageGone = !FileManager.default.fileExists(atPath: stage.output.deletingLastPathComponent().path)
        guard stageGone else { throw ContractError.invalid("The native export left its staging directory behind.") }
        let output: VideoSource?
        let cancelToSettled = cancellationRequested.map { ms($0, settled) }
        if let cancelToSettled, let cancelAcknowledgementMS {
            guard try state.jobState(job) == .cancelled, !FileManager.default.fileExists(atPath: destination.path),
                  cancelAcknowledgementMS <= 2_000, cancelToSettled <= 10_000 else {
                throw ContractError.invalid("Cancellation exceeded its limits or published an output.")
            }
            output = nil
        } else {
            guard try state.jobState(job) == .succeeded, packing.count == samples.count else {
                throw ContractError.invalid("The native export failed or skipped source frames.")
            }
            let published = try await VideoMedia.inspect(destination)
            guard published.orientedWidth == source.orientedWidth, published.orientedHeight == source.orientedHeight,
                  published.frameIndex.samples.count == samples.count, published.bitDepth == 10,
                  zip(published.frameIndex.samples, samples).allSatisfy({ $0.time == $1.time - range.start && $0.length == $1.length }) else {
                throw ContractError.invalid("The reopened ProRes master changed the source dimensions or presentation intervals.")
            }
            output = published
        }
        var overlaps = 0
        if mode == "concurrent_playback" {
            try await wait("finish concurrent playback", video: video, timeout: playbackTimeout) { !video.playing }
            guard playback.map({ $0.0 }) == samples.map(\.sampleIndex), let first = packing.first, let last = packing.last else {
                throw ContractError.invalid("Concurrent playback or export missed an exact indexed source sample.")
            }
            overlaps = playback.filter { $0.1 >= first && $0.1 <= last }.count
            guard overlaps > 0 else { throw ContractError.invalid("Playback and export did not overlap between packed frames.") }
        }
        let seconds = CMTimeGetSeconds(range.duration)
        return ExportRun(mode: mode, snapshotSHA256: ContentDigest.sha256(proof.snapshot),
            outputSHA256: output?.sha256, outputBytes: output?.byteLength, sourceFrameCount: samples.count,
            sourceSeconds: seconds, freezeAndReserveMS: ms(start, reserved), workUntilJobSettledMS: ms(reserved, settled),
            totalMS: ms(start, settled), realTimeFactor: output.map { _ in ms(start, settled) / 1_000 / seconds },
            packedFrameCount: packing.count, playbackFrameCount: playback.count, playbackAssignmentsDuringFramePacking: overlaps,
            cancelAfterPackedFrame: cancelFrame, cancelAcknowledgementMS: cancelAcknowledgementMS,
            cancelToJobSettledMS: cancelToSettled, thermalStart: thermalStart, thermalEnd: thermalEnd)
    }

    private static func verifyLockReplay(_ root: URL, sample: Int) async throws -> (inside: Float, outside: Float) {
        func rgb(_ name: String) async throws -> (inside: [Float], outside: [Float]) {
            let output = try await VideoMedia.inspect(root.appendingPathComponent(name))
            let pts = output.frameIndex.samples[sample].time
            let decoder = try await VideoMedia.openFrameSource(output, startingAt: pts)
            guard let frame = try decoder.frame(), frame.pts == pts else {
                throw ContractError.invalid("The reopened master has no exact spatial sample.")
            }
            func channels(_ x: Int, _ y: Int) -> [Float] {
                let offset = (y * output.orientedWidth + x) * 4
                return Array(frame.rgba[offset..<(offset + 3)])
            }
            return (channels(400, 240), channels(800, 480))
        }
        let baseline = try await rgb("local-1.mov")
        let locked = try await rgb("locked-1.mov")
        let inside = zip(baseline.inside, locked.inside).map { abs($0 - $1) }.max() ?? 1
        let outside = zip(baseline.outside, locked.outside).map { abs($0 - $1) }.max() ?? 0
        guard inside < 0.018, outside > 0.02 else {
            throw ContractError.invalid("The reopened master did not retain the pinned region and the surrounding exposure change.")
        }
        return (inside, outside)
    }

    private static func wait(_ action: String, video: VideoStudio, timeout: Duration = .seconds(20),
                             until completed: () -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while !completed() {
            if let issue = video.issue { throw ContractError.invalid("Could not \(action): \(issue)") }
            guard ContinuousClock.now < deadline else { throw ContractError.invalid("The benchmark timed out waiting to \(action).") }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    private static func ms(_ start: ContinuousClock.Instant, _ end: ContinuousClock.Instant) -> Double {
        let elapsed = start.duration(to: end).components
        return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
    }
}

private final class PackedFrameTrace: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [ContinuousClock.Instant] = []

    var frames: [ContinuousClock.Instant] { lock.withLock { recorded } }

    func record(_ count: Int) {
        lock.withLock {
            if count == recorded.count + 1 { recorded.append(.now) }
        }
    }
}
#endif
