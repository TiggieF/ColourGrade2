import Foundation

public struct RegionPlanningOption: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let label: String
    public let maskRevisionDigest: String
    public let sourceRange: RationalRange

    public init(id: UUID, label: String, maskRevisionDigest: String, sourceRange: RationalRange) {
        self.id = id
        self.label = label
        self.maskRevisionDigest = maskRevisionDigest
        self.sourceRange = sourceRange
    }
}

public struct RegionTargetClarification: Equatable, Sendable {
    public static let reasonCode = "TARGET_AMBIGUOUS"
    public let options: [RegionPlanningOption]
    public var reasonCode: String { Self.reasonCode }

    public init(options: [RegionPlanningOption]) {
        var seen = Set<UUID>()
        self.options = Array(options.sorted { left, right in
            if left.label != right.label { return left.label < right.label }
            return left.id.uuidString < right.id.uuidString
        }.filter { seen.insert($0.id).inserted }.prefix(4))
    }

    public var question: String {
        options.isEmpty ? "Review a mask at this frame before asking for a region change." : "Which reviewed region should change?"
    }
}

public struct RegionPlanningTarget: Equatable, Sendable {
    public let regionID: UUID
    public let label: String
    public let maskTrackID: UUID
    public let maskRevisionDigest: String
    public let sourceRange: RationalRange
    public let editableLayerIDs: [UUID]
    public let newLayerID: UUID?
    public let baselineGradeVersionID: UUID?

    public init(regionID: UUID, label: String, maskTrackID: UUID, maskRevisionDigest: String,
                sourceRange: RationalRange, editableLayerIDs: [UUID], newLayerID: UUID?,
                baselineGradeVersionID: UUID?) throws {
        let ids = [regionID, maskTrackID] + editableLayerIDs + [newLayerID, baselineGradeVersionID].compactMap { $0 }
        guard ids.allSatisfy(UUIDv7.isValid), ContentDigest.isValid(maskRevisionDigest),
              !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, label.count <= 120,
              Set(editableLayerIDs).count == editableLayerIDs.count,
              editableLayerIDs.count <= 8, !editableLayerIDs.contains(where: { $0 == newLayerID }) else {
            throw ContractError.invalid("Invalid reviewed region planning target.")
        }
        self.regionID = regionID
        self.label = label
        self.maskTrackID = maskTrackID
        self.maskRevisionDigest = maskRevisionDigest
        self.sourceRange = sourceRange
        self.editableLayerIDs = editableLayerIDs
        self.newLayerID = newLayerID
        self.baselineGradeVersionID = baselineGradeVersionID
    }

    public func wire() throws -> JSONValue {
        .object([
            "region_id": idValue(regionID), "label": .string(label),
            "mask_track_id": idValue(maskTrackID), "mask_revision_digest": .string(maskRevisionDigest),
            "source_range": try CanonicalJSON.value(sourceRange),
            "editable_layer_ids": .array(editableLayerIDs.map(idValue)),
            "new_layer_id": newLayerID.map(idValue) ?? .null,
            "baseline_grade_version_id": baselineGradeVersionID.map(idValue) ?? .null
        ])
    }

    public func validate(_ edit: RegionPlannerEdit) throws {
        let permitted: Bool
        switch edit {
        case let .setLocalParameter(id, parameter, value):
            permitted = editableLayerIDs.contains(id) && parameter.permits(value)
        case let .setLocalOpacity(id, opacity):
            permitted = editableLayerIDs.contains(id) && validOpacity(opacity)
        case let .addLocalLayer(id, track, digest, range, opacity, ops):
            permitted = id == newLayerID && matches(track, digest, range) && validOpacity(opacity)
            try ops.validated()
        case let .requestAppearanceLock(track, digest, range, baseline):
            permitted = baseline == baselineGradeVersionID && matches(track, digest, range)
        }
        guard permitted else { throw ContractError.invalid("The proposal changed a control outside the authorized reviewed region.") }
    }

    private func matches(_ track: UUID, _ digest: String, _ range: RationalRange) -> Bool {
        track == maskTrackID && digest == maskRevisionDigest && sourceRange.start <= range.start && range.end <= sourceRange.end
    }
}

public enum RegionPlannerEdit: Equatable, Sendable {
    case setLocalParameter(layerID: UUID, parameter: PlannerGradeParameter, value: JSONValue)
    case setLocalOpacity(layerID: UUID, opacity: Double)
    case addLocalLayer(layerID: UUID, maskTrackID: UUID, maskRevisionDigest: String,
                       sourceRange: RationalRange, opacity: Double, ops: OpsV1)
    case requestAppearanceLock(maskTrackID: UUID, maskRevisionDigest: String,
                               sourceRange: RationalRange, baselineGradeVersionID: UUID)

    public init(wire: JSONValue) throws {
        func require(_ fields: Set<String>) throws {
            guard case let .object(values) = wire, Set(values.keys) == fields.union(["edit_type"]) else {
                throw ContractError.invalid("Unexpected region edit fields.")
            }
        }
        func string(_ key: String) throws -> String {
            guard let value = wire[key]?.stringValue else { throw ContractError.invalid("Missing region edit field \(key).") }
            return value
        }
        func id(_ key: String) throws -> UUID { try UUIDv7.parse(string(key)) }
        func numeric(_ key: String) throws -> Double {
            guard case let .number(value)? = wire[key], validOpacity(value) else {
                throw ContractError.invalid("Opacity must be a finite number between 0 and 1.")
            }
            return value
        }
        func document<T: Decodable>(_ type: T.Type, _ key: String) throws -> T {
            guard let value = wire[key], !hasInvalidNumber(value) else { throw ContractError.invalid("Invalid \(key).") }
            return try CanonicalJSON.decode(type, from: CanonicalJSON.encode(value))
        }
        switch wire["edit_type"]?.stringValue {
        case "set_local_parameter":
            try require(["layer_id", "path", "value"])
            let path = try string("path")
            guard let parameter = PlannerGradeParameter.allCases.first(where: { $0.localPath == path }),
                  let value = wire["value"], parameter.permits(value) else {
                throw ContractError.invalid("Invalid local colour parameter.")
            }
            self = try .setLocalParameter(layerID: id("layer_id"), parameter: parameter, value: value)
        case "set_local_opacity":
            try require(["layer_id", "value"])
            self = try .setLocalOpacity(layerID: id("layer_id"), opacity: numeric("value"))
        case "add_local_layer":
            try require(["layer_id", "mask_track_id", "mask_revision_digest", "source_range", "opacity", "ops"])
            self = try .addLocalLayer(layerID: id("layer_id"), maskTrackID: id("mask_track_id"),
                maskRevisionDigest: string("mask_revision_digest"), sourceRange: document(RationalRange.self, "source_range"),
                opacity: numeric("opacity"), ops: document(OpsV1.self, "ops"))
        case "request_appearance_lock":
            try require(["mask_track_id", "mask_revision_digest", "source_range", "baseline_grade_version_id"])
            self = try .requestAppearanceLock(maskTrackID: id("mask_track_id"), maskRevisionDigest: string("mask_revision_digest"),
                sourceRange: document(RationalRange.self, "source_range"), baselineGradeVersionID: id("baseline_grade_version_id"))
        default:
            throw ContractError.invalid("Unsupported region edit.")
        }
    }

    public func wire() throws -> JSONValue {
        switch self {
        case let .setLocalParameter(id, parameter, value):
            return .object(["edit_type": .string("set_local_parameter"), "layer_id": idValue(id),
                            "path": .string(parameter.localPath), "value": value])
        case let .setLocalOpacity(id, opacity):
            return .object(["edit_type": .string("set_local_opacity"), "layer_id": idValue(id), "value": .number(opacity)])
        case let .addLocalLayer(id, track, digest, range, opacity, ops):
            return try .object(["edit_type": .string("add_local_layer"), "layer_id": idValue(id),
                "mask_track_id": idValue(track), "mask_revision_digest": .string(digest),
                "source_range": CanonicalJSON.value(range), "opacity": .number(opacity), "ops": CanonicalJSON.value(ops)])
        case let .requestAppearanceLock(track, digest, range, baseline):
            return try .object(["edit_type": .string("request_appearance_lock"), "mask_track_id": idValue(track),
                "mask_revision_digest": .string(digest), "source_range": CanonicalJSON.value(range),
                "baseline_grade_version_id": idValue(baseline)])
        }
    }

    public var rationalePath: String {
        switch self {
        case let .setLocalParameter(id, parameter, _): "/local_layers/\(id.uuidString.lowercased())\(parameter.localPath)"
        case let .setLocalOpacity(id, _): "/local_layers/\(id.uuidString.lowercased())/opacity"
        case let .addLocalLayer(id, _, _, _, _, _): "/local_layers/\(id.uuidString.lowercased())"
        case .requestAppearanceLock: "/appearance_locks"
        }
    }
}

public struct RegionPlannerCandidate: Sendable {
    public let id: UUID
    public let label: String
    public let edits: [RegionPlannerEdit]

    public init(id: UUID, label: String, edits: [RegionPlannerEdit]) {
        self.id = id
        self.label = label
        self.edits = edits
    }
}

private func idValue(_ id: UUID) -> JSONValue { .string(id.uuidString.lowercased()) }

private func validOpacity(_ value: Double) -> Bool { (0...1).contains(value) && (value != 0 || value.sign == .plus) }

private func hasInvalidNumber(_ value: JSONValue) -> Bool {
    switch value {
    case let .number(number): !number.isFinite || (number == 0 && number.sign == .minus)
    case let .array(items): items.contains(where: hasInvalidNumber)
    case let .object(fields): fields.values.contains(where: hasInvalidNumber)
    default: false
    }
}
