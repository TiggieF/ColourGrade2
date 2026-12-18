import Foundation
import ThemeGradeContracts

/// A grade as one ordinary .cube file, with how close the file is to the grade (colour contract 05, section 8).
public struct CubeExport: Sendable {
    /// What a person would notice. The number behind it is `error`.
    public enum Closeness: Sendable {
        case looksTheSame, veryClose, strongColoursDiffer
    }

    public let cube: Data
    public let size: Int
    /// The channel error that all but one colour in 10,000 stay within, from 0 to 1. Photos do about the same: see
    /// `tools/evaluation/lut_files.py`.
    public let error: Double

    public var closeness: Closeness { error <= Self.same ? .looksTheSame : error <= 5.0 / 255 ? .veryClose : .strongColoursDiffer }

    static let same = 2.0 / 255
}

extension ColorRenderer {
    /// Every grade gives a table. One that adds strong colour bends sharply where colours clip, so a table can only
    /// come close there, and the result says how close.
    public func exportCube(
        recipe: RecipeV1, lut: CubeLUT? = nil, globalOnly: Bool = false, title: String = "ThemeGrade"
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
            return try exportCube(recipe: global, lut: plain, globalOnly: globalOnly, title: title)
        }
        guard (recipe.detail == nil && recipe.finish == nil) || globalOnly else {
            throw ContractError.unsupported("A .cube can only carry colour. Export a rendered photo, or remove Clarity and the finish first.")
        }
        let hasLocalOrTimeState = !recipe.globalKeyframes.isEmpty || !recipe.localLayers.isEmpty ||
            !recipe.appearanceLocks.isEmpty
        guard !hasLocalOrTimeState || globalOnly else {
            throw ContractError.unsupported("This grade has local, locked or animated controls. Export a rendered image or a separate global-only LUT.")
        }

        let renderer = backend == .cpu ? self : try ColorRenderer(backend: .cpu)
        let sampled = RecipeV1(
            sourceAssetID: recipe.sourceAssetID, clipInstanceID: recipe.clipInstanceID,
            inputProfileID: recipe.inputProfileID, outputProfileID: recipe.outputProfileID,
            globalOps: recipe.globalOps, globalLUT: recipe.globalLUT
        )
        let probes = [CubeProbes.even, CubeProbes.nearGrey]
        let expected = try probes.map { pixels in
            try renderer.render(pixels, width: CubeProbes.width, height: CubeProbes.count / CubeProbes.width,
                                recipe: sampled, lut: lut, purpose: .export).rgba
        }
        // Most apps read 33 points a side. The bigger table is only for grades that need it.
        for size in [33, 65] {
            let table = try CubeFit.table(size: size) { grid, width, height in
                try renderer.unclipped(grid, width: width, height: height, recipe: sampled, lut: lut)
            }
            let error = try zip(probes, expected).map { try CubeProbes.error(of: table, at: $0, expected: $1) }.max() ?? 0
            if error <= CubeExport.same || size == 65 {
                let cube = table.serialized(title: title, notes: [
                    "Made with ThemeGrade for " + (recipe.inputProfileID == .sRGB ? "sRGB pictures." : "Rec. 709 video."),
                    "Colours are within \(String(format: "%.1f", error * 255)) of 255 of the grade, except about 1 in 10,000."
                ])
                return CubeExport(cube: cube, size: size, error: error)
            }
        }
        preconditionFailure("The last size always returns")
    }

    /// Encoded colours as they are before anything past black or white is cut off.
    private func unclipped(_ pixels: [Float], width: Int, height: Int, recipe: RecipeV1, lut: CubeLUT?) throws -> [Float] {
        let time = try RationalTime(ticks: 0, timescale: 1)
        let linear = try render(pixels, width: width, height: height, recipe: recipe, sourceTime: time, localLayers: [],
                                appearanceLocks: [], lut: lut, preClampWorkingLinear: true).rgba
        return CubeFit.encoded(linear, as: recipe.outputProfileID)
    }
}

/// The colours a table is checked at. Evenly spread ones say nothing about the darkest greys, which fill much of many
/// photos and are where a table is weakest, so those are checked as a group of their own.
private enum CubeProbes {
    static let count = 100_000, width = 400

    static let even = pixels { n in (radicalInverse(n, 2), radicalInverse(n, 3), radicalInverse(n, 5)) }

    static let nearGrey = pixels { n in
        let light = radicalInverse(n, 2), spread = 0.6 * radicalInverse(n, 3)
        func channel(_ base: Int) -> Double { max(0, min(1, light * light + spread * (radicalInverse(n, base) - 0.5))) }
        return (channel(5), channel(7), channel(11))
    }

    /// What all but one colour in 10,000 stay within.
    static func error(of table: CubeTable, at pixels: [Float], expected: [Float]) throws -> Double {
        try Task.checkCancellation()
        var errors = [Double](repeating: 0, count: count)
        table.vertices.withUnsafeBufferPointer { vertices in
            for i in 0..<count {
                let colour = CubeTable.trilinear(vertices, size: table.size, pixels[4 * i], pixels[4 * i + 1], pixels[4 * i + 2])
                errors[i] = max(abs(max(0, min(1, colour.0)) - Double(expected[4 * i])),
                                abs(max(0, min(1, colour.1)) - Double(expected[4 * i + 1])),
                                abs(max(0, min(1, colour.2)) - Double(expected[4 * i + 2])))
            }
        }
        return errors.sorted()[count - 1 - count / 10_000]
    }

    private static func pixels(_ colour: (Int) -> (Double, Double, Double)) -> [Float] {
        var rgba = [Float]()
        rgba.reserveCapacity(4 * count)
        for n in 1...count {
            let (r, g, b) = colour(n)
            rgba.append(Float(r))
            rgba.append(Float(g))
            rgba.append(Float(b))
            rgba.append(1)
        }
        return rgba
    }

    private static func radicalInverse(_ position: Int, _ base: Int) -> Double {
        var remainder = position, place = 1.0 / Double(base), result = 0.0
        while remainder > 0 {
            result += Double(remainder % base) * place
            remainder /= base
            place /= Double(base)
        }
        return result
    }
}
