import ThemeGradeContracts
import ThemeGradeCore
import ThemeGradePersistence

/// Resolves the immutable baseline DAG for one source sample and releases a
/// baseline's pixels once its last dependent recipe has consumed them.
enum AppearanceLockFrameRenderer {
    static func render(_ pixels: [Float], width: Int, height: Int, recipe: RecipeV1,
                       renderer: ColorRenderer, lut: CubeLUT?, time: RationalTime, sampleIndex: Int,
                       plan: FrozenLocalGrade, viewProfile: ColorProfile?, finalWorkingLinear: Bool,
                       preClampWorkingLinear: Bool = false,
                       additionalLayers: [ResolvedLocalColorLayer] = [],
                       liveLayers: [ResolvedLocalColorLayer]? = nil,
                       detailed: (DetailV1) throws -> [Float]? = { _ in nil }) throws -> RenderedFrame {
        let frame = try plan.frame(at: time, sampleIndex: sampleIndex)
        var reachable = Set<String>()
        var remainingConsumers: [String: Int] = [:]
        var baselinePixels: [String: [Float]] = [:]
        var baselineLUTs: [String: CubeLUT] = [:]
        var evaluating = Set<String>()

        func countReferences(from digest: String) throws {
            guard reachable.insert(digest).inserted else { return }
            guard let node = frame.nodes[digest] else {
                throw ContractError.invalid("A pinned appearance-lock baseline is missing from the exact frame plan.")
            }
            let parents = Set(node.appearanceLocks.map(\.lock.baselineRecipeDigest))
            for parent in parents {
                remainingConsumers[parent, default: 0] += 1
                try countReferences(from: parent)
            }
        }

        func saved(_ node: FrozenGradeFrame.Node) throws -> [ResolvedLocalColorLayer] {
            try node.localSamples.map {
                try ResolvedLocalColorLayer(operations: $0.operations, opacity: $0.opacity,
                    maskWidth: $0.width, maskHeight: $0.height, maskUInt16LE: $0.coverage, placement: $0.placement)
            }
        }

        func evaluate(_ digest: String) throws -> RenderedFrame {
            try Task.checkCancellation()
            guard evaluating.insert(digest).inserted, let node = frame.nodes[digest] else {
                throw ContractError.invalid("The exact appearance-lock frame plan is cyclic or incomplete.")
            }
            defer { evaluating.remove(digest) }
            let root = digest == frame.rootRecipeDigest
            let current = root ? recipe : node.recipe.resolved(at: time)
            let cube: CubeLUT?
            if root {
                cube = lut
            } else if let reference = current.globalLUT {
                if let cached = baselineLUTs[reference.sha256] {
                    cube = cached
                } else {
                    let artifact = try plan.baselineLUT(digest: reference.sha256)
                    let loaded = try CubeLUT.load(manifest: artifact.manifest, vertices: artifact.vertices)
                    baselineLUTs[reference.sha256] = loaded
                    cube = loaded
                }
            } else {
                cube = nil
            }

            // Unsaved area edits stand in for the root's saved layers. A baseline always keeps its own.
            var layers = try root ? liveLayers ?? saved(node) : saved(node)
            // Proposed lighting can augment the root preview, never a frozen baseline.
            if root { layers.append(contentsOf: additionalLayers) }
            let locks = try node.appearanceLocks.map { sample in
                let baselineDigest = sample.lock.baselineRecipeDigest
                let baseline: [Float]
                if let cached = baselinePixels[baselineDigest] {
                    baseline = cached
                } else {
                    baseline = try evaluate(baselineDigest).rgba
                    baselinePixels[baselineDigest] = baseline
                }
                return try ResolvedAppearanceLock(lockID: sample.lock.id, baselineRecipeDigest: baselineDigest,
                    sourceRange: sample.lock.sourceRange, maskWidth: sample.width, maskHeight: sample.height,
                    maskUInt16LE: sample.coverage, baselineRGBA: baseline)
            }
            // Each recipe gets its own pixels, so a protected place keeps the sharpness it was saved with.
            let source = try current.detail.flatMap(detailed) ?? pixels
            let rendered = try renderer.render(source, width: width, height: height, recipe: current,
                sourceTime: time, localLayers: layers, appearanceLocks: locks, lut: cube,
                viewProfile: root ? viewProfile : nil, finalWorkingLinear: root && finalWorkingLinear,
                preClampWorkingLinear: !root || preClampWorkingLinear,
                purpose: root && !preClampWorkingLinear ? nil : .analysis)
            for parent in Set(node.appearanceLocks.map(\.lock.baselineRecipeDigest)) {
                remainingConsumers[parent, default: 0] -= 1
                if remainingConsumers[parent] == 0 { baselinePixels.removeValue(forKey: parent) }
            }
            return rendered
        }

        try countReferences(from: frame.rootRecipeDigest)
        return try evaluate(frame.rootRecipeDigest)
    }
}
