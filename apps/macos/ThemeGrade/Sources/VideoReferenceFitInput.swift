import Foundation
import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradeMedia
import ThemeGradePlanning

struct VideoReferenceFitInput: Sendable {
    let payload: JSONValue
    private let artifacts: [WorkerInput]

    init(sourceBytes: Data, source: StillImage, reference: StillImage, referenceID: UUID,
         recipe: RecipeV1, time: RationalTime, facets: Set<ReferenceFacet>, strength: Double,
         lut: CubeLUT?, version: ReferenceFitVersion) throws {
        guard lut?.localContrast == nil else { throw LocalContrastRestriction.selectiveMatch }
        let imageFormat = "application/x-themegrade-rgbaf32le"
        let input = WorkerInput(filename: "video-source.rgba", bytes: sourceBytes, mediaType: imageFormat, role: "source")
        let target = WorkerInput(filename: "video-reference.rgba", bytes: reference.floatData, mediaType: imageFormat, role: "reference")
        guard case var .object(sourceFields) = input.image(width: source.width, height: source.height, profile: .rec709) else {
            throw WorkerError.protocolFailure
        }
        sourceFields["source_time"] = try CanonicalJSON.value(time)
        var inputs = [input, target]
        var lutValue: JSONValue = .null
        if let lut {
            let bytes = WorkerInput(filename: "video-lut.rgb", bytes: lut.canonicalVertices,
                mediaType: "application/x-themegrade-lut-rgbf32le", role: "source")
            inputs.append(bytes)
            lutValue = .object(["manifest": try CanonicalJSON.decode(JSONValue.self, from: lut.manifest),
                                "artifact": bytes.reference])
        }
        let recipeBytes = try CanonicalJSON.encode(recipe)
        var fields: [String: JSONValue] = [
            "source_image": .object(sourceFields),
            "reference_image": target.image(width: reference.width, height: reference.height, profile: .sRGB),
            "base_recipe": try CanonicalJSON.decode(JSONValue.self, from: recipeBytes),
            "base_recipe_digest": .string(ContentDigest.sha256(recipeBytes)), "reference_id": .uuid(referenceID),
            "options": .object(["allowed_facets": .array(facets.map(\.rawValue).sorted().map(JSONValue.string)),
                                "strength": .number(strength)]),
            "fit_bounds": .object([:]), "source_time": try CanonicalJSON.value(time), "global_lut_vertices": lutValue
        ]
        if version != .baseline { fields["fit_version"] = .string(version.rawValue) }
        payload = .object(fields)
        artifacts = inputs
    }

    func run(worker: WorkerClient, scope: WorkerScope) throws -> JSONValue {
        try worker.run(method: "reference.fit", scope: scope, payload: payload, inputs: artifacts)
    }
}
