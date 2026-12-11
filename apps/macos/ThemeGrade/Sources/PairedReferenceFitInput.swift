import Foundation
import ThemeGradeContracts
import ThemeGradeMedia
import ThemeGradePlanning

struct PairedReferenceFitInput: Sendable {
    let payload: JSONValue
    let inputs: [WorkerInput]
    private let referenceID: UUID
    private let baseDigest: String
    private let pairedDigest: String

    init(linearRGBA: [Float], source: StillImage, target: StillImage, sourceRegion: StillReferenceRectangle,
         referenceRegion: StillReferenceRectangle, referenceID: UUID, recipe: RecipeV1, sourceTime: RationalTime,
         facets: Set<ReferenceFacet>, strength: Double) throws {
        self.referenceID = referenceID
        let base = RecipeV1(sourceAssetID: recipe.sourceAssetID, clipInstanceID: recipe.clipInstanceID,
                            inputProfileID: recipe.inputProfileID, outputProfileID: recipe.outputProfileID)
        let encoded = try CanonicalJSON.encode(base)
        baseDigest = ContentDigest.sha256(encoded)
        let format = "application/x-themegrade-rgbaf32le"
        let actual = WorkerInput(filename: "source-linear.rgba", bytes: linearRGBA.withUnsafeBytes { Data($0) },
                                 mediaType: format, role: "source")
        let desired = WorkerInput(filename: "reference.rgba", bytes: target.floatData, mediaType: format, role: "reference")
        let time = try CanonicalJSON.value(sourceTime)
        let image: JSONValue = .object([
            "artifact": actual.reference, "width": .number(Double(source.width)), "height": .number(Double(source.height)),
            "profile_id": .string(recipe.inputProfileID.rawValue), "sample_encoding": .string("working_linear"),
            "source_time": time, "linear_provenance": .object([
                "source_sha256": .string(source.sourceDigest), "conversion_version": .string(RecipeV1.engineVersion),
                "source_time": time
            ])
        ])
        let paired: JSONValue = try .object(["source": Self.selection(sourceRegion, actual),
                                             "reference": Self.selection(referenceRegion, desired)])
        pairedDigest = ContentDigest.sha256(try CanonicalJSON.encode(paired))
        payload = .object([
            "fit_version": .string(ReferenceFitVersion.enhanced.rawValue), "paired_regions": paired,
            "source_image": image,
            "reference_image": desired.image(width: target.width, height: target.height, profile: .sRGB),
            "reference_id": .uuid(referenceID), "source_time": time,
            "base_recipe": try CanonicalJSON.decode(JSONValue.self, from: encoded), "base_recipe_digest": .string(baseDigest),
            "options": .object(["allowed_facets": .array(facets.map(\.rawValue).sorted().map(JSONValue.string)),
                                "strength": .number(strength)]),
            "fit_bounds": .object([:]), "global_lut_vertices": .null
        ])
        inputs = [actual, desired]
    }

    func candidate(from output: JSONValue) throws -> OpsV1 {
        guard output["paired_regions_sha256"] == .string(pairedDigest),
              output["reference_id"] == .uuid(referenceID),
              output["base_recipe_digest"] == .string(baseDigest) else { throw WorkerError.protocolFailure }
        return try ReferenceFitVersion.enhanced.candidate(from: output)
    }

    private static func selection(_ rect: StillReferenceRectangle, _ staged: WorkerInput) throws -> JSONValue {
        guard rect.isValid, let digest = staged.reference["sha256"] else { throw WorkerError.protocolFailure }
        return .object(["image_sha256": digest, "bounds_ppm": .array(rect.boundsPPM.map { .number(Double($0)) })])
    }
}
