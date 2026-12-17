import Foundation
import ThemeGradeContracts

public struct CubeExport: Sendable {
    public let cube: Data
    public let manifest: Data
    public let size: Int
    public let maximumError: Double
    public let p99Error: Double

    // These bytes were already parsed and checked against the direct renderer.
    public func validateWrittenCube(_ written: Data) throws {
        guard written == cube else {
            throw ContractError.invalid("The staged LUT differs from the validated written cube.")
        }
    }
}

/// How closely a table must follow the grade it stands for, as a difference in an encoded channel from 0 to 1.
public enum CubeAccuracy: Sendable {
    /// A .cube file that leaves the app stands in for the grade exactly.
    case file
    /// A style is a look to use on other photos. A grade that adds saturation bends sharply where colours clip,
    /// and even the largest table can differ a little there, so that table has more room (N17).
    case style

    func limits(size: Int) -> (maximum: Double, p99: Double) {
        switch self {
        case .file: (0.005, 0.0015)
        case .style: size < 65 ? (0.03, 0.003) : (0.12, 0.012)
        }
    }
}

extension ColorRenderer {
    public func exportCube(
        recipe: RecipeV1, lut: CubeLUT? = nil, inputProfile: ColorProfile? = nil, globalOnly: Bool = false,
        accuracy: CubeAccuracy = .file
    ) throws -> CubeExport {
        // A probe grid has no spatial meaning. Explicit global-only requests
        // sample the same vertices with the neighbourhood pass removed.
        if let reference = recipe.globalLUT, let lut, lut.localContrast != nil {
            guard reference.sha256 == lut.digest, reference.size == lut.size else {
                throw ContractError.invalid("The pinned LUT artifact is unavailable.")
            }
            guard globalOnly || reference.strength == 0 else {
                throw ContractError.unsupported("A .cube cannot carry local contrast. Export a rendered photo or movie, or remove local contrast first.")
            }
            let plain = try lut.withLocalContrast(nil)
            var global = recipe
            global.globalLUT = try plain.reference(strength: reference.strength)
            return try exportCube(recipe: global, lut: plain, inputProfile: inputProfile, globalOnly: globalOnly, accuracy: accuracy)
        }
        guard recipe.detail == nil || globalOnly else {
            throw ContractError.unsupported("A .cube can only carry colour. Export a rendered photo, or remove Clarity first.")
        }
        let hasLocalOrTimeState = !recipe.globalKeyframes.isEmpty || !recipe.localLayers.isEmpty ||
            !recipe.appearanceLocks.isEmpty
        guard !hasLocalOrTimeState || globalOnly else {
            throw ContractError.unsupported("This grade has local, locked or animated controls. Export a rendered image or a separate global-only LUT.")
        }

        let renderer = backend == .cpu ? self : try ColorRenderer(backend: .cpu)
        let sampled = RecipeV1(
            sourceAssetID: recipe.sourceAssetID, clipInstanceID: recipe.clipInstanceID,
            inputProfileID: inputProfile ?? recipe.inputProfileID, outputProfileID: recipe.outputProfileID,
            globalOps: recipe.globalOps, globalLUT: recipe.globalLUT
        )
        let probes = CubeValidation.probes()
        let expected = try renderer.render(probes, width: probes.count / 4, height: 1,
                                           recipe: sampled, lut: lut, purpose: .export).rgba

        for size in [17, 33, 65] {
            try Task.checkCancellation()
            let grid = CubeValidation.grid(size)
            let vertexFrame = try renderer.render(grid, width: size * size, height: size,
                                                  recipe: sampled, lut: lut, purpose: .export)
            var vertices = [Float]()
            vertices.reserveCapacity(size * size * size * 3)
            for i in stride(from: 0, to: vertexFrame.rgba.count, by: 4) {
                vertices.append(contentsOf: vertexFrame.rgba[i..<(i + 3)])
            }
            let table = CubeTable(size: size, vertices: vertices)
            guard try CubeValidation.measure(table: table, samples: probes, expected: expected).passes(accuracy.limits(size: size)) else { continue }

            let written = table.serialized()
            let reparsed = try CubeTable.parse(written)
            let errors = try CubeValidation.measure(table: reparsed, samples: probes, expected: expected)
            guard errors.passes(accuracy.limits(size: size)) else { continue }
            let manifest = try CanonicalJSON.encode(CubeExportManifest(
                sampledRecipeSHA256: ContentDigest.sha256(try CanonicalJSON.encode(sampled)),
                cubeSHA256: ContentDigest.sha256(written), inputProfileID: sampled.inputProfileID,
                outputProfileID: sampled.outputProfileID, gradeScope: globalOnly ? "global_only" : "complete_grade",
                gridSize: size, maxAbsoluteError: errors.maximum, p99AbsoluteError: errors.p99
            ))
            return CubeExport(cube: written, manifest: manifest, size: size,
                              maximumError: errors.maximum, p99Error: errors.p99)
        }
        throw ContractError.unsupported("The grade exceeds LUT accuracy limits at grid size 65. Export a rendered image.")
    }
}

private enum CubeValidation {
    struct Errors {
        let maximum: Double
        let p99: Double
        func passes(_ limits: (maximum: Double, p99: Double)) -> Bool { maximum <= limits.maximum && p99 <= limits.p99 }
    }

    static func grid(_ size: Int) -> [Float] {
        var rgba = [Float]()
        rgba.reserveCapacity(size * size * size * 4)
        let denominator = Float(size - 1)
        for blue in 0..<size {
            for green in 0..<size {
                for red in 0..<size {
                    rgba += [Float(red) / denominator, Float(green) / denominator, Float(blue) / denominator, 1]
                }
            }
        }
        return rgba
    }

    static func probes() -> [Float] {
        var rgba = [Float]()
        rgba.reserveCapacity((10_000 + 8 + 1024) * 4)
        for n in 1...10_000 {
            rgba += [radicalInverse(n, base: 2), radicalInverse(n, base: 3), radicalInverse(n, base: 5), 1]
        }
        for b in [Float(0), 1] {
            for g in [Float(0), 1] {
                for r in [Float(0), 1] { rgba += [r, g, b, 1] }
            }
        }
        for j in 0...1023 {
            let neutral = Float(j) / 1023
            rgba += [neutral, neutral, neutral, 1]
        }
        return rgba
    }

    static func measure(table: CubeTable, samples: [Float], expected: [Float]) throws -> Errors {
        var errors = [Double]()
        errors.reserveCapacity(samples.count / 4 * 3)
        for i in stride(from: 0, to: samples.count, by: 4) {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            let result = table.trilinear(samples[i..<(i + 3)])
            for channel in 0..<3 { errors.append(abs(result[channel] - Double(expected[i + channel]))) }
        }
        errors.sort()
        let index = 0.99 * Double(errors.count - 1)
        let lower = Int(index)
        let p99 = errors[lower] + (index - Double(lower)) * (errors[lower + 1] - errors[lower])
        return Errors(maximum: errors[errors.count - 1], p99: p99)
    }

    private static func radicalInverse(_ position: Int, base: Int) -> Float {
        var remainder = position
        var place = 1.0 / Double(base)
        var result = 0.0
        while remainder > 0 {
            result += Double(remainder % base) * place
            remainder /= base
            place /= Double(base)
        }
        return Float(result)
    }
}

private struct CubeExportManifest: Encodable {
    let schemaVersion = "1.0.0"
    let engineVersion = RecipeV1.engineVersion
    let vertexOrder = "r_fastest"
    let intendedPlacement = "apply_once_to_declared_encoded_input"
    let sampledRecipeSHA256: String
    let cubeSHA256: String
    let inputProfileID: ColorProfile
    let outputProfileID: ColorProfile
    let gradeScope: String
    let gridSize: Int
    let maxAbsoluteError: Double
    let p99AbsoluteError: Double

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case engineVersion = "engine_version"
        case vertexOrder = "vertex_order"
        case intendedPlacement = "intended_placement"
        case sampledRecipeSHA256 = "sampled_recipe_sha256"
        case cubeSHA256 = "cube_sha256"
        case inputProfileID = "input_profile_id"
        case outputProfileID = "output_profile_id"
        case gradeScope = "grade_scope"
        case gridSize = "grid_size"
        case maxAbsoluteError = "max_absolute_error"
        case p99AbsoluteError = "p99_absolute_error"
    }
}
