import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePersistence
import ThemeGradePlanning

struct OutputBinding {
    let preset: String
    let outputProfile: ColorProfile
    let mediaKind: String
    let container: String
    let contentWidth: Int?
    let contentHeight: Int?
    let encodedWidth: Int?
    let encodedHeight: Int?
    let alphaPolicy: String
    let background: [Double]?
    let imageQuality: Double?
    let video: JSONValue
    let audio: JSONValue
    let frameRate: JSONValue
    let platform: JSONValue
    var sourceRange: RationalRange? = nil
    var handlePlan: VideoHandlePlan? = nil
}

enum NativeExportSnapshot {
    static func freeze(
        state: ProjectCoordinator, project: ProjectRecord, clip: ClipRecord, asset: AssetRecord, recipe: RecipeV1,
        output: OutputBinding, destinationToken: UUID = UUIDv7.make()
    ) throws -> Data {
        try prepare(state: state, project: project, clip: clip, asset: asset, recipe: recipe, output: output,
                    destinationToken: destinationToken).snapshot
    }

    static func prepare(
        state: ProjectCoordinator, project: ProjectRecord, clip: ClipRecord, asset: AssetRecord, recipe: RecipeV1,
        output: OutputBinding, destinationToken: UUID
    ) throws -> (snapshot: Data, localGrade: FrozenLocalGrade?) {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "developer"
        guard let manifest = NativeCapabilities.localRecord(), manifest.supports(preset: output.preset) else {
            throw ContractError.unsupported("This export preset needs a successful local media self-test.")
        }
        let capabilityID = manifest.capabilityID
        let capability = try store(state, .object([
            "schema_version": .string("1.0.0"), "capability_id": .uuid(capabilityID),
            "build": .string(build), "encoder": .string(output.mediaKind == "video" ? "AVAssetWriter" : "ImageIO/themegrade-cube"),
             "os": .string(ProcessInfo.processInfo.operatingSystemVersionString), "preset_id": .string(output.preset),
            "verified_native_capabilities": try CanonicalJSON.value(manifest)
        ]), role: "encoder_capability")
        let grade = try state.grade(id: clip.workingGradeID)
        let digest = ContentDigest.sha256(try CanonicalJSON.encode(recipe))
        guard grade.recipeDigest == digest, recipe.clipInstanceID == clip.id, grade.mappingID == clip.mappingID,
              recipe.sourceAssetID == asset.id, clip.projectID == project.id else {
            throw ContractError.invalid("Export grade and source bindings disagree.")
        }
        let localGrade: FrozenLocalGrade?
        if recipe.localLayers.isEmpty {
            localGrade = nil
        } else {
            guard output.mediaKind == "video", let sourceRange = output.sourceRange else {
                throw ContractError.unsupported("Local colour layers need an exact indexed video export range.")
            }
            localGrade = try state.freezeLocalGrade(gradeID: grade.id, sourceRange: sourceRange)
        }
        let mapping = try state.clipMappingDigest(clipID: clip.id, mappingID: clip.mappingID)
        var dependencies = [capability, digest, mapping, asset.probeDigest]
        dependencies.append(contentsOf: localGrade?.dependencyDigests ?? [])
        if let index = asset.frameIndexDigest { dependencies.append(index) }
        if let lut = recipe.globalLUT {
            dependencies.append(lut.sha256)
            let value = try CanonicalJSON.decode(JSONValue.self, from: state.artifact(digest: lut.sha256))
            if let vertices = value["vertex_blob_sha256"]?.stringValue { dependencies.append(vertices) }
        }
        var mappingDigest = mapping
        if let sourceRange = output.sourceRange {
            var exportMapping: [String: JSONValue] = [
                "schema_version": .string("1.0.0"), "source_range": try CanonicalJSON.value(sourceRange),
                "clip_mapping_digest": .string(mapping), "rate_numerator": .number(1), "rate_denominator": .number(1)
            ]
            if let handles = output.handlePlan {
                guard handles.exportRange == sourceRange else {
                    throw ContractError.invalid("Export handle plan and frozen source range disagree.")
                }
                exportMapping["handles"] = try CanonicalJSON.value(handles)
            }
            mappingDigest = try store(state, .object(exportMapping), role: "export_mapping", dependencies: [mapping])
            dependencies.append(mappingDigest)
        }

        var conversion: String?
        if output.outputProfile != recipe.outputProfileID {
            conversion = try store(state, .object([
                "schema_version": .string("1.0.0"), "conversion_id": .string("tg-export-linear-profile-1"),
                "engine_version": .string(RecipeV1.engineVersion), "working_space_id": .string(RecipeV1.workingSpace),
                "output_profile_id": .string(output.outputProfile.rawValue),
                "clip_profiles": .array([.object([
                    "clip_instance_id": .uuid(clip.id), "recipe_digest": .string(digest),
                    "recipe_output_profile_id": .string(recipe.outputProfileID.rawValue)
                ])])
            ]), role: "output_conversion", dependencies: [digest])
            if let conversion { dependencies.append(conversion) }
        }
        func dimension(_ value: Int?) -> JSONValue { value.map { .number(Double($0)) } ?? .null }
        let cw = dimension(output.contentWidth), ch = dimension(output.contentHeight)
        let padding = output.encodedWidth != output.contentWidth || output.encodedHeight != output.contentHeight
        let resizing = output.contentWidth.map { $0 != asset.width } == true || output.contentHeight.map { $0 != asset.height } == true
        let settings = try store(state, .object([
            "schema_version": .string("1.0.0"), "settings_version": .string("tg-encoding-1"),
            "preset_id": .string(output.preset), "encoder_capability_id": .uuid(capabilityID),
            "capability_record_digest": .string(capability), "media_kind": .string(output.mediaKind),
            "container": .string(output.container), "output_profile_id": .string(output.outputProfile.rawValue),
            "content_width": cw, "content_height": ch, "encoded_width": dimension(output.encodedWidth),
            "encoded_height": dimension(output.encodedHeight),
            "clean_aperture": cw == .null ? .null : .object(["x": .number(0), "y": .number(0), "width": cw, "height": ch]),
            "resize_mode": .string(resizing ? "box_area_linear" : "none"),
            "padding_mode": .string(padding ? "edge_to_even" : "none"), "alpha_policy": .string(output.alphaPolicy),
            "background_linear_rgb": output.background.map { .array($0.map(JSONValue.number)) } ?? .null,
            "image_quality": output.imageQuality.map(JSONValue.number) ?? .null,
            "video_settings": output.video, "audio_settings": output.audio, "platform_encoder_settings": output.platform
        ]), role: "encoding_settings", dependencies: [capability])
        dependencies.append(settings)

        let snapshot = JSONValue.object([
            "schema_version": .string("1.0.0"), "export_id": .uuid(UUIDv7.make()), "project_id": .uuid(project.id),
            "project_revision": .string(String(project.revision)), "grade_bindings": .array([.object([
                "clip_instance_id": .uuid(clip.id), "grade_version_id": .uuid(grade.id), "recipe_digest": .string(digest)
            ])]), "source_bindings": .array([.object([
                "source_asset_id": .uuid(asset.id), "source_digest": .string(asset.sha256),
                "interpretation_digest": .string(asset.probeDigest),
                "frame_index_digest": asset.frameIndexDigest.map(JSONValue.string) ?? .null
            ])]), "timeline_mapping": .array([.object([
                "clip_instance_id": .uuid(clip.id), "clip_mapping_version_id": .uuid(clip.mappingID),
                "mapping_digest": .string(mappingDigest)
            ])]), "dependency_digests": .array(Set(dependencies).sorted().map(JSONValue.string)),
            "output_preset_id": .string(output.preset), "output_profile_id": .string(output.outputProfile.rawValue),
            "output_conversion_plan_digest": conversion.map(JSONValue.string) ?? .null,
            "encoding_settings_digest": .string(settings), "timing_mode": .string(output.frameRate == .null
                ? "preserve_source_timing" : "cfr_sample_hold"),
            "frame_rate": output.frameRate, "audio_policy": .string(output.audio == .null ? "omit" : "preserve_programme"),
            "handle_duration": try CanonicalJSON.value(output.handlePlan?.requested ?? RationalTime(ticks: 0, timescale: 1)),
            "encoder_capability_id": .uuid(capabilityID), "destination_token": .uuid(destinationToken)
        ])
        let result = try CanonicalJSON.encode(snapshot)
        _ = try state.putArtifact(result, mediaType: "application/json", role: "export_snapshot",
                                  dependencies: Set(dependencies).sorted())
        return (result, localGrade)
    }

    private static func store(_ state: ProjectCoordinator, _ object: JSONValue, role: String,
                              dependencies: [String] = []) throws -> String {
        try state.putArtifact(CanonicalJSON.encode(object), mediaType: "application/json", role: role,
                              dependencies: dependencies)
    }
}
