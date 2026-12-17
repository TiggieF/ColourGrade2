import AVFoundation
import SwiftUI
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence

struct VideoExportRecoveryView: View {
    let video: VideoStudio

    var body: some View {
        if let state = video.studio.coordinator, let projectID = video.project?.id,
           let jobs = try? state.recoverableVideoExports(projectID: projectID), !jobs.isEmpty {
            DisclosureGroup("Recoverable exports") {
                ForEach(jobs) { job in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(job.filename)
                            Text(job.state.rawValue.capitalized).font(.caption).foregroundStyle(Desk.muted)
                        }
                        Spacer()
                        Button("Retry Frozen Export") { video.retryVideoExport(job.ticket) }
                    }
                }
            }
            .disabled(video.operation != nil || video.studio.nativeExport != nil)
        }
    }
}

struct FrozenVideoRetry {
    let asset: AssetRecord
    let clipID: UUID
    let gradeID: UUID
    let recipeDigest: String
    private let frameIndexDigest: String
    private let mappingID: UUID?
    private let dependencies: Set<String>
    private let mappingRange: RationalRange
    private let settings: JSONValue
    private let mode: JSONValue

    init(state: ProjectCoordinator, ticket: JobTicket) throws {
        let snapshot = try CanonicalJSON.decode(JSONValue.self, from: state.jobInput(ticket))
        func artifact(_ digest: String?) throws -> JSONValue {
            guard let digest else { throw Self.bad }
            return try CanonicalJSON.decode(JSONValue.self, from: state.artifact(digest: digest))
        }
        guard let grade = snapshot["grade_bindings"]?.arrayValue?.only,
              let source = snapshot["source_bindings"]?.arrayValue?.only,
              let mapping = snapshot["timeline_mapping"]?.arrayValue?.only,
              let sourceID = source["source_asset_id"]?.stringValue.flatMap(UUID.init(uuidString:)),
              let clipID = grade["clip_instance_id"]?.stringValue.flatMap(UUID.init(uuidString:)),
              let gradeID = grade["grade_version_id"]?.stringValue.flatMap(UUID.init(uuidString:)),
              let recipeDigest = grade["recipe_digest"]?.stringValue,
              let expectedSource = source["source_digest"]?.stringValue,
              let interpretation = source["interpretation_digest"]?.stringValue,
              let frameIndexDigest = source["frame_index_digest"]?.stringValue,
              let mode = snapshot["frame_rate"],
              mapping["clip_instance_id"] == grade["clip_instance_id"],
              snapshot["project_id"]?.stringValue == ticket.projectID?.uuidString.lowercased(),
              snapshot["timing_mode"]?.stringValue == (mode == .null ? "preserve_source_timing" : "cfr_sample_hold") else {
            throw Self.bad
        }
        let asset = try state.asset(id: sourceID)
        let settings = try artifact(snapshot["encoding_settings_digest"]?.stringValue)
        let capability = try artifact(settings["capability_record_digest"]?.stringValue)
        let mappingManifest = try artifact(mapping["mapping_digest"]?.stringValue)
        guard asset.sha256 == expectedSource, asset.frameIndexDigest == frameIndexDigest, asset.probeDigest == interpretation,
              let range = mappingManifest["source_range"], settings["preset_id"] == snapshot["output_preset_id"],
              settings["media_kind"]?.stringValue == "video",
              settings["output_profile_id"]?.stringValue == ColorProfile.rec709.rawValue,
              settings["encoder_capability_id"] == snapshot["encoder_capability_id"],
              capability["capability_id"] == snapshot["encoder_capability_id"],
              capability["os"]?.stringValue == ProcessInfo.processInfo.operatingSystemVersionString,
              capability["build"]?.stringValue == (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "developer") else {
            throw Self.bad
        }
        self.asset = asset
        self.clipID = clipID
        self.gradeID = gradeID
        self.recipeDigest = recipeDigest
        self.frameIndexDigest = frameIndexDigest
        mappingID = mapping["clip_mapping_version_id"]?.stringValue.flatMap(UUID.init(uuidString:))
        dependencies = Set(snapshot["dependency_digests"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        mappingRange = try CanonicalJSON.decode(RationalRange.self, from: CanonicalJSON.encode(range))
        self.settings = settings
        self.mode = mode
    }

    func localPlan(state: ProjectCoordinator, recipe: RecipeV1) throws -> FrozenLocalGrade? {
        guard recipe.hasSpatialEdits else { return nil }
        guard try state.grade(id: gradeID).mappingID == mappingID else { throw Self.bad }
        let plan = try state.freezeLocalGrade(gradeID: gradeID, sourceRange: mappingRange)
        guard Set(plan.dependencyDigests).isSubset(of: dependencies) else { throw Self.bad }
        return plan
    }

    func rebuild(_ source: VideoSource) throws -> (options: VideoEncodeOptions, geometry: VideoOutputGeometry) {
        let platform = settings["platform_encoder_settings"]
        guard platform?["source_color_format"]?.stringValue ?? AssetRecord.ordinaryColorFormat == source.colorFormat.rawValue else {
            throw VideoMediaError.unsupported("The colour format was changed after this export. Export the video again.")
        }
        guard source.sha256 == asset.sha256,
              ContentDigest.sha256(try CanonicalJSON.encode(source.frameIndex)) == frameIndexDigest,
              let preset = settings["preset_id"]?.stringValue.flatMap(VideoEncodePreset.init(rawValue:)),
              let video = settings["video_settings"], let rate = video["expected_frame_rate"] else { throw Self.bad }
        let n = try Self.int32(rate["numerator"]), d = try Self.int32(rate["denominator"])
        let geometry = try VideoOutputGeometry(sourceWidth: source.orientedWidth, sourceHeight: source.orientedHeight,
                                               review: preset == .reviewH264)
        guard geometry.width == (try Self.integer(settings["encoded_width"])),
              geometry.height == (try Self.integer(settings["encoded_height"])),
              geometry.contentWidth == (try Self.integer(settings["content_width"])),
              geometry.contentHeight == (try Self.integer(settings["content_height"])) else { throw Self.bad }
        let timing: VideoEncodeTiming
        if mode == .null {
            timing = .preserveSource
        } else {
            timing = try .cfrSampleHold(numerator: Self.int32(mode["numerator"]), denominator: Self.int32(mode["denominator"]))
        }
        let preserveAudio = settings["audio_settings"] != .null
        if preserveAudio {
            guard let sourceAudio = source.audio, sourceAudio.supported, let audio = settings["audio_settings"],
                  sourceAudio.sampleRate == (try Self.integer(audio["sample_rate"])),
                  sourceAudio.channels == (try Self.integer(audio["channels"])) else { throw Self.bad }
        }
        let start = CMTime(value: mappingRange.start.ticks, timescale: mappingRange.start.timescale)
        let end = CMTime(value: mappingRange.end.ticks, timescale: mappingRange.end.timescale)
        guard start >= source.frameIndex.coverage.start, end <= source.frameIndex.coverage.end, end > start else {
            throw Self.bad
        }
        return (VideoEncodeOptions(width: geometry.width, height: geometry.height,
                                   range: CMTimeRange(start: start, end: end), preset: preset,
                                   preserveAudio: preserveAudio, expectedFrameRateNumerator: n,
                                   expectedFrameRateDenominator: d, timing: timing, sourcePixelFormat: source.decoderPixelFormat,
                                   contentWidth: geometry.contentWidth, contentHeight: geometry.contentHeight), geometry)
    }

    private static var bad: VideoMediaError {
        .read("The frozen export settings cannot be verified with this build or source.")
    }

    private static func integer(_ value: JSONValue?) throws -> Int {
        guard case let .number(raw) = value, let result = Int(exactly: raw), result > 0 else { throw bad }
        return result
    }

    private static func int32(_ value: JSONValue?) throws -> Int32 {
        guard let result = Int32(exactly: try integer(value)) else { throw bad }
        return result
    }
}

private extension Collection {
    var only: Element? { count == 1 ? first : nil }
}
