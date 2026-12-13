import Foundation
import ThemeGradeContracts
import ThemeGradeMasks

public struct LocalGradeSample: Sendable {
    public let placement: LocalLayerV1.Placement
    public let operations: OpsV1
    public let opacity: Double
    public let width: Int
    public let height: Int
    public let coverage: Data
}

public struct AppearanceLockSample: Sendable {
    public let lock: AppearanceLockV1
    public let width: Int
    public let height: Int
    public let coverage: Data
}

public struct FrozenGradeFrame: Sendable {
    public struct Node: Sendable {
        public let recipe: RecipeV1
        public let localSamples: [LocalGradeSample]
        public let appearanceLocks: [AppearanceLockSample]
    }

    public let rootRecipeDigest: String
    public let nodes: [String: Node]
}

private struct IndexedMaskSource {
    let binding: MaskSourceBinding
    let range: RationalRange
    let times: [RationalTime]

    func index(atOrAfter time: RationalTime) -> Int {
        var lower = 0
        var upper = times.count
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if times[middle] < time { lower = middle + 1 }
            else { upper = middle }
        }
        return lower
    }

    func activeIndices(_ range: RationalRange, restrictedTo restriction: RationalRange? = nil) -> Range<Int> {
        let first = index(atOrAfter: max(range.start, restriction?.start ?? range.start))
        let after = index(atOrAfter: min(range.end, restriction?.end ?? range.end))
        return first..<max(first, after)
    }

    func exactIndices(_ range: RationalRange) throws -> Range<Int> {
        let indices = activeIndices(range)
        guard !indices.isEmpty, try exactRange(indices) == range else { throw MaskBundleError.invalidReview }
        return indices
    }

    func exactRange(_ indices: Range<Int>) throws -> RationalRange {
        let after = indices.upperBound
        return try RationalRange(start: times[indices.lowerBound], end: after == times.count ? range.end : times[after])
    }

    func frame(_ index: Int) -> MaskFrameIdentity { .init(sampleIndex: index, pts: times[index]) }
}

private struct GradeMaskBinding: Sendable {
    let bundle: MaskBundle
    let frames: Range<Int>
    let forFinalExport: Bool

    func coverage(_ frame: MaskFrameIdentity) throws -> (String, Int) {
        let sample = try bundle.sample(for: frame, forFinalExport: forFinalExport)
        guard sample.visibility != .unknown else { throw MaskBundleError.reviewRequired }
        return (sample.maskBlobSHA256, bundle.size.width * bundle.size.height * 2)
    }
}

private struct GradeFrameNode: Sendable {
    let recipe: RecipeV1
    let locals: [(LocalLayerV1, GradeMaskBinding)]
    let locks: [(AppearanceLockV1, GradeMaskBinding)]
}

/// Immutable recipe and mask identities. Plane and LUT bytes are verified by digest when requested.
public struct FrozenLocalGrade: Sendable {
    public let dependencyDigests: [String]
    private let recipeDigest: String
    private let sourceAssetID: UUID
    private let clipID: UUID
    private let sourceDigest: String
    private let frameIndexDigest: String
    private let sourceRange: RationalRange?
    private let times: [RationalTime]
    private let nodes: [String: GradeFrameNode]
    private let lutPins: [String: String]
    private let store: ContentStore

    fileprivate init(recipeDigest: String, clipID: UUID, source: IndexedMaskSource, sourceRange: RationalRange?,
                     nodes: [String: GradeFrameNode], lutPins: [String: String],
                     dependencyDigests: [String], store: ContentStore) {
        self.recipeDigest = recipeDigest
        self.clipID = clipID
        sourceAssetID = source.binding.sourceAssetID
        sourceDigest = source.binding.sourceMediaDigest
        frameIndexDigest = source.binding.frameIndexDigest
        self.sourceRange = sourceRange
        times = source.times
        self.nodes = nodes
        self.lutPins = lutPins
        self.dependencyDigests = dependencyDigests
        self.store = store
    }

    public func validatePreview(recipe: RecipeV1, sourceDigest: String, frameIndexDigest: String) throws {
        guard sourceRange == nil, clipID == recipe.clipInstanceID, sourceAssetID == recipe.sourceAssetID,
              let frozen = nodes[recipeDigest]?.recipe, frozen.localLayers == recipe.localLayers,
              frozen.appearanceLocks == recipe.appearanceLocks, frozen.inputProfileID == recipe.inputProfileID,
              frozen.appearanceLocks.isEmpty || frozen.outputProfileID == recipe.outputProfileID,
              self.sourceDigest == sourceDigest, self.frameIndexDigest == frameIndexDigest else {
            throw MaskBundleError.sourceMismatch
        }
    }

    public func validateExport(recipe: RecipeV1, sourceDigest: String, frameIndexDigest: String,
                               sourceRange: RationalRange) throws {
        guard self.sourceRange == sourceRange, self.sourceDigest == sourceDigest,
              self.frameIndexDigest == frameIndexDigest,
              ContentDigest.sha256(try CanonicalJSON.encode(recipe)) == recipeDigest else {
            throw MaskBundleError.sourceMismatch
        }
    }

    public func baselineLUT(digest: String) throws -> (manifest: Data, vertices: Data) {
        guard let vertices = lutPins[digest] else { throw PersistenceError.invalid("LUT is outside the frozen recipe closure") }
        return (try store.get(digest, maxBytes: 512 * 1024 * 1024),
                try store.get(vertices, maxBytes: 512 * 1024 * 1024))
    }

    public func samples(at time: RationalTime, sampleIndex: Int) throws -> [LocalGradeSample] {
        let identity = try frameIdentity(at: time, sampleIndex: sampleIndex)
        guard let node = nodes[recipeDigest] else { throw AppearanceLockError.invalidBaseline }
        return try localSamples(node, at: identity)
    }

    public func frame(at time: RationalTime, sampleIndex: Int) throws -> FrozenGradeFrame {
        let identity = try frameIdentity(at: time, sampleIndex: sampleIndex)
        var resolved: [String: FrozenGradeFrame.Node] = [:]
        func visit(_ digest: String) throws {
            if resolved[digest] != nil { return }
            guard let node = nodes[digest] else { throw AppearanceLockError.invalidBaseline }
            let locals = try localSamples(node, at: identity)
            var locks: [AppearanceLockSample] = []
            for (lock, binding) in node.locks where binding.frames.contains(sampleIndex) {
                let coverage = try readCoverage(binding, identity)
                locks.append(.init(lock: lock, width: binding.bundle.size.width,
                                   height: binding.bundle.size.height, coverage: coverage))
            }
            resolved[digest] = .init(recipe: node.recipe, localSamples: locals, appearanceLocks: locks)
            for sample in locks { try visit(sample.lock.baselineRecipeDigest) }
        }
        try visit(recipeDigest)
        return FrozenGradeFrame(rootRecipeDigest: recipeDigest, nodes: resolved)
    }

    private func frameIdentity(at time: RationalTime, sampleIndex: Int) throws -> MaskFrameIdentity {
        guard times.indices.contains(sampleIndex), times[sampleIndex] == time,
              sourceRange.map({ $0.start <= time && time < $0.end }) ?? true else {
            throw MaskBundleError.missingSample(sampleIndex)
        }
        return MaskFrameIdentity(sampleIndex: sampleIndex, pts: time)
    }

    private func localSamples(_ node: GradeFrameNode, at identity: MaskFrameIdentity) throws -> [LocalGradeSample] {
        var samples: [LocalGradeSample] = []
        for (layer, binding) in node.locals where binding.frames.contains(identity.sampleIndex) {
            guard let ops = layer.operations(at: identity.pts) else { continue }
            let coverage = try readCoverage(binding, identity)
            samples.append(.init(placement: layer.placement, operations: ops, opacity: layer.opacity, width: binding.bundle.size.width,
                                 height: binding.bundle.size.height, coverage: coverage))
        }
        return samples
    }

    private func readCoverage(_ binding: GradeMaskBinding, _ identity: MaskFrameIdentity) throws -> Data {
        let (digest, count) = try binding.coverage(identity)
        let bytes = try store.get(digest, maxBytes: Int64(count))
        guard bytes.count == count else { throw MaskBundleError.planeDigestMismatch }
        return bytes
    }
}

extension ProjectCoordinator {
    public func previewLocalGrade(gradeID: UUID) throws -> FrozenLocalGrade {
        try localGradePlan(gradeID: gradeID, sourceRange: nil)
    }

    public func freezeLocalGrade(gradeID: UUID, sourceRange: RationalRange) throws -> FrozenLocalGrade {
        try localGradePlan(gradeID: gradeID, sourceRange: sourceRange)
    }

    private func localGradePlan(gradeID: UUID, sourceRange: RationalRange?) throws -> FrozenLocalGrade {
        try locked {
            let grade = try grade(id: gradeID)
            let recipe = try readRecipe(digest: grade.recipeDigest)
            let asset = try asset(id: grade.sourceAssetID)
            let source = try indexedMaskSource(asset, clipID: grade.clipID, mappingID: grade.mappingID)
            let projectID = try gradeOccurrenceProject(clipID: grade.clipID, asset: asset)
            guard recipe.clipInstanceID == grade.clipID, recipe.sourceAssetID == asset.id,
                  recipe.inputProfileID == asset.profile else { throw MaskBundleError.sourceMismatch }
            let closure = try verifiedGradeClosure(grade, recipe: recipe, asset: asset)
            if let sourceRange { _ = try source.exactIndices(sourceRange) }

            // A baseline needs a frame only when some active path reaches it. Keep disjoint intervals disjoint.
            let demand = try frameDemand(closure, source: source, sourceRange: sourceRange)
            var dependencies = Set(closure.nodes.keys).subtracting([grade.recipeDigest])
            var nodes: [String: GradeFrameNode] = [:]
            var lutPins: [String: String] = [:]
            for (digest, entry) in closure.nodes {
                guard let active = demand[digest], !active.isEmpty else { continue }
                if let lut = try verifyLUT(entry.recipe) {
                    lutPins[lut.manifest] = lut.vertices
                    dependencies.formUnion([lut.manifest, lut.vertices])
                }
                var locals: [(LocalLayerV1, GradeMaskBinding)] = []
                var locks: [(AppearanceLockV1, GradeMaskBinding)] = []
                for layer in entry.recipe.localLayers {
                    let ranges = active.compactMap { frameIntersection($0, source.activeIndices(layer.sourceRange)) }
                    for frames in ranges {
                        let (binding, pins) = try prepareMask(layer.maskTrackID, digest: layer.maskRevisionDigest,
                            frames: frames, projectID: projectID, clipID: grade.clipID,
                            mappingID: grade.mappingID, asset: asset, source: source, reviewed: sourceRange != nil)
                        dependencies.formUnion(pins)
                        locals.append((layer, binding))
                    }
                }
                for lock in entry.recipe.appearanceLocks {
                    let ranges = active.compactMap { frameIntersection($0, source.activeIndices(lock.sourceRange)) }
                    for frames in ranges {
                        let (binding, pins) = try prepareMask(lock.maskTrackID, digest: lock.maskRevisionDigest,
                            frames: frames, projectID: projectID, clipID: grade.clipID,
                            mappingID: grade.mappingID, asset: asset, source: source, reviewed: true)
                        dependencies.formUnion(pins)
                        locks.append((lock, binding))
                    }
                }
                try verifyLockOverlap(locks, source: source, asset: asset)
                nodes[digest] = .init(recipe: entry.recipe, locals: locals, locks: locks)
            }
            return FrozenLocalGrade(recipeDigest: grade.recipeDigest, clipID: grade.clipID, source: source,
                sourceRange: sourceRange, nodes: nodes, lutPins: lutPins, dependencyDigests: dependencies.sorted(),
                store: store)
        }
    }

    private func frameDemand(_ closure: GradeRecipeClosure, source: IndexedMaskSource,
                             sourceRange: RationalRange?) throws -> [String: [Range<Int>]] {
        let initial = try sourceRange.map { try source.exactIndices($0) } ?? source.times.indices
        var demand = [closure.rootDigest: [initial]]
        var pending = [closure.rootDigest]
        while let digest = pending.popLast() {
            guard let entry = closure.nodes[digest], let requested = demand[digest] else {
                throw AppearanceLockError.invalidBaseline
            }
            for lock in entry.recipe.appearanceLocks {
                let baseline = lock.baselineRecipeDigest
                let available = source.activeIndices(lock.sourceRange)
                var ranges = demand[baseline, default: []]
                ranges += requested.compactMap { frameIntersection($0, available) }
                var merged: [Range<Int>] = []
                for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                    if let last = merged.last, last.upperBound >= range.lowerBound {
                        merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
                    } else {
                        merged.append(range)
                    }
                }
                if merged != demand[baseline, default: []] {
                    demand[baseline] = merged
                    pending.append(baseline)
                }
            }
        }
        return demand
    }

    private func frameIntersection(_ lhs: Range<Int>, _ rhs: Range<Int>) -> Range<Int>? {
        let first = max(lhs.lowerBound, rhs.lowerBound)
        let after = min(lhs.upperBound, rhs.upperBound)
        return first < after ? first..<after : nil
    }

    func validateLocalMaskBindings(_ recipe: RecipeV1, asset: AssetRecord, mappingID: UUID) throws {
        guard !recipe.localLayers.isEmpty || !recipe.appearanceLocks.isEmpty else { return }
        let source = try maskSourceMetadata(asset, clipID: recipe.clipInstanceID, mappingID: mappingID)
        let masks = recipe.localLayers.map { ($0.maskTrackID, $0.maskRevisionDigest, $0.sourceRange) } +
            recipe.appearanceLocks.map { ($0.maskTrackID, $0.maskRevisionDigest, $0.sourceRange) }
        if asset.mediaKind == .still, !recipe.localLayers.allSatisfy({ $0.keyframes.isEmpty }) {
            throw PersistenceError.invalid("A local grade on a still image is static.")
        }
        for (track, digest, active) in masks {
            guard source.range.start <= active.start, active.end <= source.range.end,
                  asset.mediaKind == .video || active == source.range else { throw MaskBundleError.sourceMismatch }
            _ = try gradeMask(track, digest: digest, clipID: recipe.clipInstanceID, asset: asset, source: source.binding)
        }
    }

    func authenticatedRegionMask(clip: ClipRecord, digest: String, range: RationalRange)
        throws -> (regionID: UUID, trackID: UUID, label: String) {
        let clipRange = try clipSourceRange(clipID: clip.id)
        guard ContentDigest.isValid(digest), clipRange.start <= range.start, range.end <= clipRange.end else {
            throw MaskBundleError.sourceMismatch
        }
        let asset = try asset(id: clip.sourceAssetID)
        let source = try indexedMaskSource(asset, clipID: clip.id, mappingID: clip.mappingID)
        let row = try required(Self.maskRevisionRows + "WHERE g.clip_instance_id=? AND r.manifest_sha256=?",
                               [.uuid(clip.id), .text(digest)], label: "Reviewed region mask")
        let trackID = try row.id("mask_track_id")
        _ = try prepareMask(trackID, digest: digest, frames: source.exactIndices(range), projectID: clip.projectID,
                            clipID: clip.id, mappingID: clip.mappingID, asset: asset, source: source, reviewed: true)
        return try (row.id("region_id"), trackID, row.text("label"))
    }

    private func indexedMaskSource(_ asset: AssetRecord, clipID: UUID, mappingID: UUID) throws -> IndexedMaskSource {
        let source = try maskSourceMetadata(asset, clipID: clipID, mappingID: mappingID)
        let times = asset.mediaKind == .still ? [source.range.start]
            : try Self.verifyFrameIndex(artifact(digest: source.binding.frameIndexDigest), sourceRange: source.range)
        return IndexedMaskSource(binding: source.binding, range: source.range, times: times)
    }

    func gradeOccurrenceProject(clipID: UUID, asset: AssetRecord) throws -> UUID {
        let row = try required("SELECT project_id,source_asset_id FROM clip_instances WHERE id=?",
                               [.uuid(clipID)], label: "Grade occurrence")
        guard try row.id("source_asset_id") == asset.id else { throw MaskBundleError.sourceMismatch }
        return try row.id("project_id")
    }

    private func gradeMask(_ track: UUID, digest: String, clipID: UUID, asset: AssetRecord,
                           source: MaskSourceBinding) throws -> (SQLRow, MaskBundle) {
        let rows = try db.query(Self.maskRevisionRows + "WHERE g.clip_instance_id=? AND r.mask_track_id=? AND r.manifest_sha256=?",
                                [.uuid(clipID), .uuid(track), .text(digest)])
        guard rows.count == 1, let row = rows.first else { throw MaskBundleError.sourceMismatch }
        let bundle = try maskBundle(row)
        guard try row.id("source_asset_id") == asset.id, try row.id("shot_source_id") == asset.id,
              bundle.binding == source, bundle.maskTrackID == track, bundle.revisionID == (try row.id("id")),
              asset.mediaKind == .video || bundle.creationMethod == .manual else {
            throw MaskBundleError.sourceMismatch
        }
        guard bundle.reviewState != .rejected else { throw MaskBundleError.reviewRequired }
        let edges = try db.query("""
            SELECT role, child_sha256 FROM blob_edges WHERE parent_sha256=? AND role IN ('mask_coverage','mask_confidence')
            """, [.text(digest)])
        var coverage = Set<String>()
        var confidence = Set<String>()
        for edge in edges {
            let child = try edge.text("child_sha256")
            if try edge.text("role") == "mask_coverage" { coverage.insert(child) }
            else { confidence.insert(child) }
        }
        guard bundle.samples.allSatisfy({ coverage.contains($0.maskBlobSHA256) && confidence.contains($0.confidenceBlobSHA256) }) else {
            throw PersistenceError.corrupt("The mask revision is missing a coverage or confidence dependency")
        }
        return (row, bundle)
    }

    private func prepareMask(_ track: UUID, digest: String, frames: Range<Int>, projectID: UUID, clipID: UUID,
                             mappingID: UUID, asset: AssetRecord, source: IndexedMaskSource, reviewed: Bool)
        throws -> (GradeMaskBinding, [String]) {
        let (row, stored) = try gradeMask(track, digest: digest, clipID: clipID, asset: asset, source: source.binding)
        var pins = [digest]
        let bundle: MaskBundle
        if reviewed {
            bundle = try authenticateMaskForFinalExport(projectID: projectID, clipID: clipID, mappingID: mappingID,
                regionID: row.id("region_id"), manifestDigest: digest, sourceBinding: source.binding,
                sourceRange: source.exactRange(frames))
            try bundle.validateCoverage(frames.map(source.frame), boundTo: source.binding, forFinalExport: true)
            guard let review = bundle.samples.first?.provenance.reviewEventID else { throw MaskBundleError.reviewRequired }
            let event = try required("SELECT payload_sha256 FROM project_events WHERE id=?", [.uuid(review)], label: "Mask review event")
            pins.append(try event.text("payload_sha256"))
        } else {
            bundle = stored
        }
        return (GradeMaskBinding(bundle: bundle, frames: frames, forFinalExport: reviewed), pins)
    }
}

extension ProjectCoordinator {
    func validateAppearanceAdmission(_ closure: GradeRecipeClosure, previous: RecipeV1?, clipID: UUID,
                                     mappingID: UUID, asset: AssetRecord) throws {
        let source = try indexedMaskSource(asset, clipID: clipID, mappingID: mappingID)
        let projectID = try gradeOccurrenceProject(clipID: clipID, asset: asset)
        for (digest, node) in closure.nodes.sorted(by: { $0.key < $1.key }) {
            var locks: [(AppearanceLockV1, GradeMaskBinding)] = []
            for lock in node.recipe.appearanceLocks {
                let frames = try source.exactIndices(lock.sourceRange)
                let (binding, _) = try prepareMask(lock.maskTrackID, digest: lock.maskRevisionDigest,
                    frames: frames, projectID: projectID, clipID: clipID, mappingID: mappingID,
                    asset: asset, source: source, reviewed: true)
                locks.append((lock, binding))
            }
            try verifyLockOverlap(locks, source: source, asset: asset)
            if digest == closure.rootDigest, let previous {
                try verifyLocalLockChanges(node.recipe, previous: previous, locks: locks, source: source, asset: asset)
            }
        }
    }

    @discardableResult
    func verifyStoredAppearanceGrade(_ gradeID: UUID) throws -> (recipe: RecipeV1, unlockEvent: UUID?) {
        let record = try grade(id: gradeID)
        let recipe = try self.recipe(gradeID: gradeID)
        let previous = try record.parentID.map { try readRecipe(digest: grade(id: $0).recipeDigest) }
        var unlockEvent: UUID?
        if let previous {
            if !previous.appearanceLocks.isEmpty && record.provenance == "appearance_unlock" {
                unlockEvent = try savedUnlockEvent(record, recipe: recipe, previous: previous)
            } else {
                try validateLockTransition(recipe, previous: previous, unlocking: [])
            }
        }
        if !recipe.appearanceLocks.isEmpty {
            let asset = try asset(id: record.sourceAssetID)
            let closure = try verifiedGradeClosure(record, recipe: recipe, asset: asset)
            try validateAppearanceAdmission(closure, previous: previous, clipID: record.clipID,
                                            mappingID: record.mappingID, asset: asset)
        }
        return (recipe, unlockEvent)
    }

    func verifyGradeArtifactBudget(_ closure: GradeRecipeClosure) throws {
        var roots = Set<String>()
        for node in closure.nodes.values {
            roots.formUnion(node.recipe.localLayers.map(\.maskRevisionDigest))
            roots.formUnion(node.recipe.appearanceLocks.map(\.maskRevisionDigest))
            if let lut = node.recipe.globalLUT { roots.insert(lut.sha256) }
        }
        guard !roots.isEmpty else { return }
        let values = Array(repeating: "(?)", count: roots.count).joined(separator: ",")
        let budget = try required("""
            WITH RECURSIVE deps(digest) AS (
                VALUES \(values)
                UNION
                SELECT e.child_sha256 FROM blob_edges e JOIN deps d ON d.digest=e.parent_sha256
                WHERE e.role<>'managed_original'
                LIMIT 250001
            )
            SELECT COUNT(*) AS objects, COUNT(b.sha256) AS registered, COALESCE(SUM(MIN(b.byte_length,536870913)),0) AS bytes,
                   COALESCE(MAX(b.byte_length),0) AS largest
            FROM deps LEFT JOIN blob_records b ON b.sha256=deps.digest
            """, roots.sorted().map(SQLValue.text), label: "Recipe artifact closure")
        guard try budget.int("objects") == budget.int("registered") else {
            throw PersistenceError.corrupt("A mask or LUT artifact is unregistered")
        }
        guard try budget.int("objects") <= 250_000, try budget.int("bytes") <= 4 * 1024 * 1024 * 1024,
              try budget.int("largest") <= 512 * 1024 * 1024 else {
            throw AppearanceLockError.resourceLimit("The mask and LUT dependencies exceed the artifact budget.")
        }
    }

    private func verifyLockOverlap(_ locks: [(AppearanceLockV1, GradeMaskBinding)], source: IndexedMaskSource,
                                   asset: AssetRecord) throws {
        var tested = Set<MaskPlanePair>()
        let ordered = locks.sorted { left, right in
            if left.0.id != right.0.id { return left.0.id.uuidString < right.0.id.uuidString }
            return left.1.frames.lowerBound < right.1.frames.lowerBound
        }
        for (firstIndex, first) in ordered.enumerated() {
            for second in ordered.dropFirst(firstIndex + 1) {
                guard first.0.baselineRecipeDigest != second.0.baselineRecipeDigest,
                      let frames = frameIntersection(first.1.frames, second.1.frames) else { continue }
                for index in frames {
                    let frame = source.frame(index)
                    if try masksOverlap(first.1, second.1, at: frame, asset: asset, tested: &tested) {
                        throw AppearanceLockError.overlap(first: first.0.id, firstRange: first.0.sourceRange,
                                                          second: second.0.id, secondRange: second.0.sourceRange)
                    }
                }
            }
        }
    }

    private func verifyLocalLockChanges(_ current: RecipeV1, previous: RecipeV1,
                                        locks: [(AppearanceLockV1, GradeMaskBinding)],
                                        source: IndexedMaskSource, asset: AssetRecord) throws {
        guard !locks.isEmpty, current.localLayers != previous.localLayers else { return }
        let before = Dictionary(uniqueKeysWithValues: previous.localLayers.map { ($0.id, $0) })
        let after = Dictionary(uniqueKeysWithValues: current.localLayers.map { ($0.id, $0) })
        let priorOrder = previous.localLayers.map(\.id).filter { after[$0] != nil }
        let nextOrder = current.localLayers.map(\.id).filter { before[$0] != nil }
        let moved = Set(zip(priorOrder, nextOrder).filter { $0.0 != $0.1 }.flatMap { [$0.0, $0.1] })
        let ids = Set(before.keys).union(after.keys).sorted { $0.uuidString < $1.uuidString }
        var tested = Set<MaskPlanePair>()
        for id in ids where before[id] != after[id] || moved.contains(id) {
            for layer in [before[id], after[id]].compactMap({ $0 }) where layer.opacity != 0 {
                let active = source.activeIndices(layer.sourceRange)
                for (lock, lockBinding) in locks {
                    guard let frames = frameIntersection(active, lockBinding.frames) else { continue }
                    let (_, bundle) = try gradeMask(layer.maskTrackID, digest: layer.maskRevisionDigest,
                        clipID: current.clipInstanceID, asset: asset, source: source.binding)
                    let local = GradeMaskBinding(bundle: bundle, frames: frames, forFinalExport: false)
                    for index in frames {
                        let frame = source.frame(index)
                        guard let ops = layer.operations(at: frame.pts), ops != .identity else { continue }
                        let sameEffect = before[id]?.operations(at: frame.pts) == after[id]?.operations(at: frame.pts)
                            && before[id]?.maskRevisionDigest == after[id]?.maskRevisionDigest
                            && before[id]?.opacity == after[id]?.opacity
                            && before[id]?.placement == after[id]?.placement
                        if sameEffect && !moved.contains(id) { continue }
                        if try masksOverlap(local, lockBinding, at: frame, asset: asset, tested: &tested) {
                            throw AppearanceLockError.localChange(layer: id, lock: lock.id, sourceRange: lock.sourceRange)
                        }
                    }
                }
            }
        }
    }

    private struct MaskPlanePair: Hashable {
        let first: String
        let second: String
        let firstWidth: Int
        let secondWidth: Int
    }

    private func masksOverlap(_ first: GradeMaskBinding, _ second: GradeMaskBinding, at frame: MaskFrameIdentity,
                              asset: AssetRecord, tested: inout Set<MaskPlanePair>) throws -> Bool {
        let (a, aCount) = try first.coverage(frame)
        let (b, bCount) = try second.coverage(frame)
        let pair = a < b
            ? MaskPlanePair(first: a, second: b, firstWidth: first.bundle.size.width, secondWidth: second.bundle.size.width)
            : MaskPlanePair(first: b, second: a, firstWidth: second.bundle.size.width, secondWidth: first.bundle.size.width)
        guard tested.insert(pair).inserted else { return false }
        let aBytes = try store.get(a, maxBytes: Int64(aCount))
        let bBytes = a == b ? aBytes : try store.get(b, maxBytes: Int64(bCount))
        let aSize = first.bundle.size
        let bSize = second.bundle.size
        let left = try MaskPlane(size: aSize, littleEndianBytes: aBytes)
        let right = try MaskPlane(size: bSize, littleEndianBytes: bBytes)
        guard let aBounds = maskSupport(aBytes, size: aSize), let bBounds = maskSupport(bBytes, size: bSize),
              let x = frameIntersection(sourcePixels(aBounds.x, count: asset.width), sourcePixels(bBounds.x, count: asset.width)),
              let y = frameIntersection(sourcePixels(aBounds.y, count: asset.height), sourcePixels(bBounds.y, count: asset.height)) else {
            return false
        }
        for row in y {
            let py = (Double(row) + 0.5) / Double(asset.height)
            for column in x {
                let px = (Double(column) + 0.5) / Double(asset.width)
                let point = MaskPoint(x: px, y: py)
                if left.coverage(at: point) > 1e-6 && right.coverage(at: point) > 1e-6 { return true }
            }
        }
        return false
    }

    private func maskSupport(_ bytes: Data, size: MaskRasterSize) -> (x: ClosedRange<Double>, y: ClosedRange<Double>)? {
        bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> (ClosedRange<Double>, ClosedRange<Double>)? in
            var x0 = size.width
            var y0 = size.height
            var x1 = -1
            var y1 = -1
            for row in 0..<size.height {
                for column in 0..<size.width {
                    let offset = (row * size.width + column) * 2
                    guard raw[offset] != 0 || raw[offset + 1] != 0 else { continue }
                    x0 = min(x0, column)
                    x1 = max(x1, column)
                    y0 = min(y0, row)
                    y1 = max(y1, row)
                }
            }
            guard x0 <= x1 else { return nil }
            // A nonzero texel can affect points up to one texel center away after interpolation.
            let x = ((Double(x0) - 0.5) / Double(size.width))...((Double(x1) + 1.5) / Double(size.width))
            let y = ((Double(y0) - 0.5) / Double(size.height))...((Double(y1) + 1.5) / Double(size.height))
            return (x, y)
        }
    }

    private func sourcePixels(_ support: ClosedRange<Double>, count: Int) -> Range<Int> {
        let first = max(0, Int(floor(support.lowerBound * Double(count) - 0.5)))
        let after = min(count, Int(ceil(support.upperBound * Double(count) - 0.5)) + 1)
        return first..<max(first, after)
    }
}
