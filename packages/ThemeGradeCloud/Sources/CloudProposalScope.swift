import Foundation
import ThemeGradeContracts

public typealias CloudGradeParameter = PlannerGradeParameter

public struct CloudProposalScope: Sendable {
    public let contextID: UUID
    public let projectID: UUID
    public let projectRevision: Int64
    public let sourceAssetID: UUID
    public let clipInstanceID: UUID
    public let clipMappingVersionID: UUID
    public let baseGradeVersionID: UUID
    public let themeID: UUID
    public let themeVersionID: UUID
    public let proposalID: UUID
    public let candidateIDs: [UUID]
    public let allowedParameters: Set<CloudGradeParameter>
    public let allowedLUTs: [LUTReference]
    public let mayClearGlobalLUT: Bool
    public let approvedExampleIDs: Set<UUID>
    public let evidenceIDs: Set<UUID>
    public let ambiguityOptionIDs: Set<UUID>
    public let maximumEdits: Int
    public let regionTarget: RegionPlanningTarget?

    public init(
        contextID: UUID, projectID: UUID, projectRevision: Int64, sourceAssetID: UUID, clipInstanceID: UUID,
        clipMappingVersionID: UUID, baseGradeVersionID: UUID, themeID: UUID, themeVersionID: UUID, proposalID: UUID,
        candidateIDs: [UUID], allowedParameters: Set<CloudGradeParameter> = Set(CloudGradeParameter.allCases),
        allowedLUTs: [LUTReference] = [], mayClearGlobalLUT: Bool = false,
        approvedExampleIDs: Set<UUID> = [], evidenceIDs: Set<UUID> = [], ambiguityOptionIDs: Set<UUID> = [],
        maximumEdits: Int = 32, regionTarget: RegionPlanningTarget? = nil
    ) throws {
        let identifiers = [contextID, projectID, sourceAssetID, clipInstanceID, clipMappingVersionID, baseGradeVersionID,
                           themeID, themeVersionID, proposalID] + candidateIDs + Array(approvedExampleIDs)
            + Array(evidenceIDs) + Array(ambiguityOptionIDs)
        guard identifiers.allSatisfy(UUIDv7.isValid),
              projectRevision >= 0, (1...3).contains(candidateIDs.count),
              Set(candidateIDs).count == candidateIDs.count, (1...32).contains(maximumEdits),
              allowedLUTs.count <= 32, approvedExampleIDs.count <= 3, evidenceIDs.count <= 64,
              ambiguityOptionIDs.count <= 32,
              regionTarget?.baselineGradeVersionID.map({ $0 == baseGradeVersionID }) ?? true else {
            throw CloudPlannerError.invalidScope
        }
        for lut in allowedLUTs { try lut.validated() }
        self.contextID = contextID
        self.projectID = projectID
        self.projectRevision = projectRevision
        self.sourceAssetID = sourceAssetID
        self.clipInstanceID = clipInstanceID
        self.clipMappingVersionID = clipMappingVersionID
        self.baseGradeVersionID = baseGradeVersionID
        self.themeID = themeID
        self.themeVersionID = themeVersionID
        self.proposalID = proposalID
        self.candidateIDs = candidateIDs
        self.allowedParameters = regionTarget == nil ? allowedParameters : []
        self.allowedLUTs = regionTarget == nil ? allowedLUTs : []
        self.mayClearGlobalLUT = regionTarget == nil && mayClearGlobalLUT
        self.approvedExampleIDs = approvedExampleIDs
        self.evidenceIDs = evidenceIDs
        self.ambiguityOptionIDs = ambiguityOptionIDs
        self.maximumEdits = maximumEdits
        self.regionTarget = regionTarget
    }

    var bindings: [String: JSONValue] {
        [
            "schema_version": .string("1.0.0"),
            "proposal_id": proposalID.wire,
            "context_id": contextID.wire,
            "expected_project_revision": .string(String(projectRevision)),
            "base_grade_version_id": baseGradeVersionID.wire,
            "theme_id": themeID.wire,
            "theme_version_id": themeVersionID.wire,
            "source_asset_id": sourceAssetID.wire,
            "clip_instance_id": clipInstanceID.wire
        ]
    }

    func inputSchema(includedExampleIDs: Set<UUID>) throws -> JSONValue {
        let paths = allowedParameters.sorted { $0.rawValue < $1.rawValue }
        var edits: [JSONValue] = paths.map { path in
            schemaObject([
                "edit_type": constant("set_global_parameter"), "path": constant(path.rawValue),
                "value": path.schema, "purpose": oneOfStrings(["technical_correction", "aesthetic"])
            ])
        }
        var permittedLUTs = try allowedLUTs.map { JSONValue.object(["const": try CanonicalJSON.value($0)]) }
        if mayClearGlobalLUT { permittedLUTs.append(.object(["const": .null])) }
        if !permittedLUTs.isEmpty {
            edits.append(schemaObject([
                "edit_type": constant("set_global_lut"), "lut": .object(["oneOf": .array(permittedLUTs)])
            ]))
        }
        if regionTarget == nil, !includedExampleIDs.isEmpty {
            edits.append(schemaObject([
                "edit_type": constant("select_reference"), "approved_example_id": idSchema(includedExampleIDs)
            ]))
        }

        if let regionTarget { edits += regionEditSchema(regionTarget) }
        let editCases: JSONValue = edits.isEmpty ? .bool(false) : .object(["oneOf": .array(edits)])
        let evidence = evidenceIDs.subtracting(approvedExampleIDs.subtracting(includedExampleIDs))
        let candidate = schemaObject([
            "candidate_id": idSchema(Set(candidateIDs)),
            "label": boundedString(80),
            "edits": arraySchema(editCases, min: 1, max: maximumEdits),
            "rationale": schemaObject([
                "summary": boundedString(2000),
                "evidence_ids": arraySchema(idSchema(evidence), min: 0, max: 16),
                "edit_paths": arraySchema(boundedString(256), min: 0, max: maximumEdits)
            ])
        ])
        let needInput = schemaObject([
            "reason_code": boundedString(64), "question": boundedString(500),
            "option_ids": arraySchema(idSchema(ambiguityOptionIDs), min: 2, max: 4)
        ])
        let fields = bindings.mapValues { JSONValue.object(["const": $0]) }.merging([
            "status": oneOfStrings(["proposed", "no_change", "needs_input"]),
            "candidates": arraySchema(candidate, min: 0, max: candidateIDs.count),
            "needs_input": .object(["oneOf": .array([.object(["type": .string("null")]), needInput])])
        ]) { _, new in new }
        return schemaObject(fields, optional: ["explanation": boundedString(500)])
    }

    func normalize(_ proposed: JSONValue, identity: JSONValue,
                   includedExampleIDs: Set<UUID>) throws -> JSONValue {
        guard case var .object(fields) = proposed, bindings.allSatisfy({ fields[$0.key] == $0.value }),
              let status = fields["status"]?.stringValue,
              let candidates = fields["candidates"]?.arrayValue,
              let needsInput = fields["needs_input"] else { throw CloudPlannerError.invalidProposal }
        let requiredKeys = Set(bindings.keys).union(["status", "candidates", "needs_input"])
        var allowedKeys = requiredKeys.union(["planner_identity"])
        if status == "no_change" { allowedKeys.insert("explanation") }
        guard Set(fields.keys).isSubset(of: allowedKeys), requiredKeys.isSubset(of: Set(fields.keys)),
              fields["planner_identity"].map({ $0 == identity }) ?? true else {
            throw CloudPlannerError.invalidProposal
        }
        switch status {
        case "no_change":
            guard candidates.isEmpty, needsInput == .null, hasBoundedText(fields["explanation"], max: 500) else {
                throw CloudPlannerError.invalidProposal
            }
        case "needs_input":
            guard case let .object(request) = needsInput, candidates.isEmpty,
                  Set(request.keys) == ["reason_code", "question", "option_ids"],
                  hasBoundedText(request["reason_code"], max: 64), hasBoundedText(request["question"], max: 500),
                  let options = request["option_ids"]?.arrayValue, (2...4).contains(options.count),
                  Set(options.compactMap(\.stringValue)).count == options.count,
                  options.allSatisfy({ ambiguityOptionIDs.containsWire($0) }) else {
                throw CloudPlannerError.invalidProposal
            }
        case "proposed":
            guard needsInput == .null, (1...candidateIDs.count).contains(candidates.count) else {
                throw CloudPlannerError.invalidProposal
            }
            var ids = Set<String>()
            for candidate in candidates {
                let id = try validateCandidate(candidate, includedExampleIDs: includedExampleIDs)
                guard ids.insert(id).inserted else { throw CloudPlannerError.invalidProposal }
            }
        default:
            throw CloudPlannerError.invalidProposal
        }
        fields["planner_identity"] = identity
        return .object(fields)
    }

    private func validateCandidate(_ value: JSONValue, includedExampleIDs: Set<UUID>) throws -> String {
        guard case let .object(candidate) = value, Set(candidate.keys) == ["candidate_id", "label", "edits", "rationale"],
              let id = candidate["candidate_id"]?.stringValue, Set(candidateIDs).containsWire(.string(id)),
              hasBoundedText(candidate["label"], max: 80),
              let edits = candidate["edits"]?.arrayValue, (1...maximumEdits).contains(edits.count),
              case let .object(rationale)? = candidate["rationale"],
              Set(rationale.keys) == ["summary", "evidence_ids", "edit_paths"],
              hasBoundedText(rationale["summary"], max: 2000),
              let evidence = rationale["evidence_ids"]?.arrayValue, evidence.count <= 16,
              let paths = rationale["edit_paths"]?.arrayValue, paths.count <= maximumEdits else {
            throw CloudPlannerError.invalidProposal
        }
        let permittedEvidence = evidenceIDs.subtracting(approvedExampleIDs.subtracting(includedExampleIDs))
        guard evidence.allSatisfy({ permittedEvidence.containsWire($0) }) else { throw CloudPlannerError.invalidProposal }
        var changedPaths = Set<String>()
        for edit in edits {
            if let path = try validateEdit(edit, includedExampleIDs: includedExampleIDs) { changedPaths.insert(path) }
        }
        guard paths.allSatisfy({ $0.stringValue.map(changedPaths.contains) ?? false }) else {
            throw CloudPlannerError.invalidProposal
        }
        return id
    }

    private func validateEdit(_ value: JSONValue, includedExampleIDs: Set<UUID>) throws -> String? {
        if let regionTarget {
            do {
                let operation = try RegionPlannerEdit(wire: value)
                try regionTarget.validate(operation)
                return operation.rationalePath
            } catch { throw CloudPlannerError.invalidProposal }
        }
        guard case let .object(edit) = value else { throw CloudPlannerError.invalidProposal }
        switch edit["edit_type"]?.stringValue {
        case "set_global_parameter":
            guard Set(edit.keys) == ["edit_type", "path", "value", "purpose"],
                  let path = edit["path"]?.stringValue.flatMap(CloudGradeParameter.init(rawValue:)),
                  allowedParameters.contains(path), path.permits(edit["value"]),
                  let purpose = edit["purpose"]?.stringValue,
                  ["technical_correction", "aesthetic"].contains(purpose) else { throw CloudPlannerError.invalidProposal }
            return path.rawValue
        case "select_reference":
            guard Set(edit.keys) == ["edit_type", "approved_example_id"],
                  let id = edit["approved_example_id"], includedExampleIDs.containsWire(id) else {
                throw CloudPlannerError.invalidProposal
            }
            return nil
        case "set_global_lut":
            guard Set(edit.keys) == ["edit_type", "lut"], let lut = edit["lut"] else {
                throw CloudPlannerError.invalidProposal
            }
            if lut == .null && mayClearGlobalLUT { return "/global_lut" }
            let permitted = try allowedLUTs.contains { try CanonicalJSON.value($0) == lut }
            guard permitted else { throw CloudPlannerError.invalidProposal }
            return "/global_lut"
        default:
            throw CloudPlannerError.invalidProposal
        }
    }
    public func regionCandidates(_ proposal: JSONValue) throws -> [RegionPlannerCandidate] {
        guard let target = regionTarget, bindings.allSatisfy({ proposal[$0.key] == $0.value }),
              proposal["status"] == .string("proposed"),
              let candidates = proposal["candidates"]?.arrayValue,
              (1...candidateIDs.count).contains(candidates.count) else { throw CloudPlannerError.invalidProposal }
        return try candidates.map { candidate in
            guard let id = candidate["candidate_id"]?.stringValue.flatMap(UUID.init(uuidString:)),
                  candidateIDs.contains(id), let label = candidate["label"]?.stringValue,
                  let values = candidate["edits"]?.arrayValue, (1...maximumEdits).contains(values.count) else {
                throw CloudPlannerError.invalidProposal
            }
            do {
                let edits = try values.map { value in
                    let edit = try RegionPlannerEdit(wire: value)
                    try target.validate(edit)
                    return edit
                }
                return RegionPlannerCandidate(id: id, label: label, edits: edits)
            } catch { throw CloudPlannerError.invalidProposal }
        }
    }

}

private func regionEditSchema(_ target: RegionPlanningTarget) -> [JSONValue] {
    let localLayerIDs = idSchema(Set(target.editableLayerIDs))
    let opacity: JSONValue = .object(["type": .string("number"), "minimum": .number(0), "maximum": .number(1)])
    let time = schemaObject([
        "ticks": .object(["type": .string("string"), "pattern": .string("^-?(0|[1-9][0-9]*)$")]),
        "timescale": .object(["type": .string("integer"), "minimum": .number(1), "maximum": .number(Double(Int32.max))])
    ])
    let mask: [String: JSONValue] = [
        "mask_track_id": constant(target.maskTrackID.uuidString.lowercased()),
        "mask_revision_digest": constant(target.maskRevisionDigest),
        "source_range": schemaObject(["start": time, "end": time])
    ]
    var cases = [JSONValue]()
    if !target.editableLayerIDs.isEmpty {
        cases += PlannerGradeParameter.allCases.map { path in
            schemaObject(["edit_type": constant("set_local_parameter"), "layer_id": localLayerIDs,
                          "path": constant(path.localPath), "value": path.schema])
        }
        cases.append(schemaObject(["edit_type": constant("set_local_opacity"), "layer_id": localLayerIDs, "value": opacity]))
    }
    if let layerID = target.newLayerID {
        let operations = [
            ("exposure", ["ev": PlannerGradeParameter.exposure.schema]),
            ("balance", ["warmth": PlannerGradeParameter.warmth.schema, "tint": PlannerGradeParameter.tint.schema]),
            ("contrast", ["amount": PlannerGradeParameter.contrast.schema]),
            ("curve", ["y": PlannerGradeParameter.curve.schema]),
            ("split_tone", ["shadow_rgb": PlannerGradeParameter.shadowRGB.schema,
                             "highlight_rgb": PlannerGradeParameter.highlightRGB.schema]),
            ("saturation", ["amount": PlannerGradeParameter.saturation.schema])
        ].map { id, parameters in schemaObject(["op_id": constant(id), "params": schemaObject(parameters)]) }
        let ops = arraySchema(.object(["oneOf": .array(operations)]), min: 6, max: 6)
        cases.append(schemaObject(mask.merging([
            "edit_type": constant("add_local_layer"), "layer_id": constant(layerID.uuidString.lowercased()),
            "opacity": opacity, "ops": ops
        ]) { left, _ in left }))
    }
    if let baseline = target.baselineGradeVersionID {
        cases.append(schemaObject(mask.merging([
            "edit_type": constant("request_appearance_lock"),
            "baseline_grade_version_id": constant(baseline.uuidString.lowercased())
        ]) { left, _ in left }))
    }
    return cases
}

private func schemaObject(_ required: [String: JSONValue], optional: [String: JSONValue] = [:]) -> JSONValue {
    .object([
        "type": .string("object"),
        "additionalProperties": .bool(false),
        "properties": .object(required.merging(optional) { first, _ in first }),
        "required": .array(required.keys.sorted().map(JSONValue.string))
    ])
}

private func arraySchema(_ items: JSONValue, min: Int, max: Int) -> JSONValue {
    .object(["type": .string("array"), "items": items, "minItems": .number(Double(min)), "maxItems": .number(Double(max))])
}

private func boundedString(_ count: Int) -> JSONValue {
    .object(["type": .string("string"), "minLength": .number(1), "maxLength": .number(Double(count))])
}

private func hasBoundedText(_ value: JSONValue?, max: Int) -> Bool {
    value?.stringValue.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= max } ?? false
}

private func constant(_ text: String) -> JSONValue {
    .object(["const": .string(text)])
}

private func oneOfStrings(_ values: [String]) -> JSONValue {
    .object(["type": .string("string"), "enum": .array(values.map(JSONValue.string))])
}

private func idSchema(_ ids: Set<UUID>) -> JSONValue {
    ids.isEmpty ? .bool(false) : oneOfStrings(ids.map(\.uuidString).map { $0.lowercased() }.sorted())
}

extension UUID {
    var wire: JSONValue { .string(uuidString.lowercased()) }
}

private extension Set<UUID> {
    func containsWire(_ value: JSONValue) -> Bool {
        guard let canonical = value.stringValue, let id = UUID(uuidString: canonical),
              id.uuidString.lowercased() == canonical else { return false }
        return contains(id)
    }
}
