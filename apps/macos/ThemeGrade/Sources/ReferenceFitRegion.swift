import Foundation
import ThemeGradeContracts
import ThemeGradeMasks
import ThemeGradeMedia
import ThemeGradePersistence

enum ReferenceFitRegion {
    struct Prepared: Sendable {
        let rgba: Data
        var recipe: RecipeV1
    }

    struct CoveragePlane {
        let size: MaskRasterSize
        let bytes: Data

        init(width: Int, height: Int, bytes: Data) throws {
            size = try MaskRasterSize(width: width, height: height)
            guard bytes.count == width * height * 2 else { throw MaskRasterError.invalidPlaneLength }
            self.bytes = bytes
        }
    }

    static func prepare(sample: StillImage, resolved: RecipeV1, frame: VideoFrameSample,
                        plan: FrozenLocalGrade?, keepsLayers: Bool = false) throws -> Prepared {
        try prepare(sample: sample, resolved: resolved, time: frame.pts, sampleIndex: frame.sampleIndex, plan: plan,
                    keepsLayers: keepsLayers)
    }

    /// `keepsLayers` leaves places with an area's adjustments in the analysis: those are added after the whole-photo
    /// ones being fitted. Protected places never change, so they are always left out.
    static func prepare(sample: StillImage, resolved: RecipeV1, time: RationalTime, sampleIndex: Int,
                        plan: FrozenLocalGrade?, keepsLayers: Bool = false) throws -> Prepared {
        guard resolved.hasSpatialEdits else { return Prepared(rgba: sample.floatData, recipe: resolved) }
        guard let plan else {
            throw ContractError.invalid("Matching requires a saved grade with reviewed region coverage.")
        }
        let frozen = try plan.frame(at: time, sampleIndex: sampleIndex)
        guard let node = frozen.nodes[frozen.rootRecipeDigest], node.recipe.resolved(at: time) == resolved else {
            throw ContractError.invalid("The reviewed regions no longer match this grade and source sample.")
        }
        var planes: [CoveragePlane] = []
        for lock in node.appearanceLocks {
            planes.append(try CoveragePlane(width: lock.width, height: lock.height, bytes: lock.coverage))
        }
        for layer in node.localSamples where !keepsLayers && layer.opacity > 0 && layer.operations != .identity {
            planes.append(try CoveragePlane(width: layer.width, height: layer.height, bytes: layer.coverage))
        }

        // The worker fits global controls only. Its analysis source excludes every pixel
        // touched by a pinned lock or, unless the caller keeps them, an active local grade. The candidate retains those
        // effects from the complete base recipe and renders them through the normal path.
        var analysisRecipe = resolved
        analysisRecipe.localLayers = []
        analysisRecipe.appearanceLocks = []
        let rgba = try excludingRegions(in: sample.rgba, width: sample.width, height: sample.height, planes: planes)
        return Prepared(rgba: rgba.withUnsafeBytes { Data($0) }, recipe: analysisRecipe)
    }

    static func excludingRegions(in pixels: [Float], width: Int, height: Int, planes: [CoveragePlane]) throws -> [Float] {
        guard !planes.isEmpty else { return pixels }
        var output = pixels
        for plane in planes {
            let columns = contributingTexels(pixelCount: width, texelCount: plane.size.width)
            let rows = contributingTexels(pixelCount: height, texelCount: plane.size.height)
            try plane.bytes.withUnsafeBytes { (coverage: UnsafeRawBufferPointer) in
                for (row, maskRows) in rows.enumerated() {
                    try Task.checkCancellation()
                    for (column, maskColumns) in columns.enumerated() {
                        let index = (row * width + column) * 4
                        guard output[index + 3] > 0 else { continue }
                        let covered = maskRows.contains { maskRow in
                            let base = maskRow * plane.size.width * 2
                            return maskColumns.contains { maskColumn in
                                let offset = base + maskColumn * 2
                                return coverage[offset] != 0 || coverage[offset + 1] != 0
                            }
                        }
                        if covered {
                            output[index] = 0
                            output[index + 1] = 0
                            output[index + 2] = 0
                            output[index + 3] = 0
                        }
                    }
                }
            }
        }
        guard stride(from: 3, to: output.count, by: 4).contains(where: { output[$0] >= 0.99 }) else {
            throw ContractError.invalid("No unprotected area remains for a reference fit at this frame.")
        }
        return output
    }

    private static func contributingTexels(pixelCount: Int, texelCount: Int) -> [Range<Int>] {
        // A bilinear mask texel contributes within one texel of its centre.
        // Test that support against the whole proxy pixel footprint, including
        // thin geometry that lies between proxy pixel centres.
        let denominator = pixelCount * 2
        return (0..<pixelCount).map { index in
            let left = 2 * index * texelCount - 3 * pixelCount
            let right = 2 * (index + 1) * texelCount + pixelCount
            let first = left < 0 ? 0 : left / denominator + 1
            let afterLast = min(texelCount, (right + denominator - 1) / denominator)
            return first..<afterLast
        }
    }
}
