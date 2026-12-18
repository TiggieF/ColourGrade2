import Foundation
import ThemeGradeContracts

struct BundleRows {
    static let tables: Set<String> = [
        "themes", "theme_versions", "projects", "source_assets", "reference_asset_members",
        "reference_selection_versions", "reference_selection_members", "clip_instances", "clip_mapping_versions", "shots",
        "grade_versions", "regions", "mask_tracks", "mask_revisions", "feedback_events", "comparisons", "feedback_revocations", "approved_examples",
        "theme_example_members", "theme_feedback_members", "theme_rules", "theme_rule_members",
        "blob_records", "blob_edges", "project_events", "removals"
    ]

    struct Column {
        let name: String
        let kind: String
        let primaryOrder: Int64
    }

    struct ForeignKey {
        let table: String
        let from: String
        let to: String
    }

    struct Schema {
        let columns: [Column]
        let foreignKeys: [[ForeignKey]]

        var primaryKey: [Column] {
            columns.filter { $0.primaryOrder > 0 }.sorted { $0.primaryOrder < $1.primaryOrder }
        }
    }

    private let db: SQLiteConnection
    let schemas: [String: Schema]
    let mediaPolicy: BundleMediaPolicy
    let projectID: UUID?
    let supportingTheme: (id: UUID, version: UUID)?
    /// What was removed from the project stays at home, unless its theme was taught from it.
    private let removed: Set<RemovedItem.ID>
    private(set) var data: [String: [String: [String: WireValue]]] = [:]
    private var pending: [(String, SQLRow)] = []

    init(db: SQLiteConnection, mediaPolicy: BundleMediaPolicy, projectID: UUID?,
         supportingTheme: (id: UUID, version: UUID)? = nil) throws {
        removed = Set(try db.query("SELECT kind,item_id FROM removals").compactMap { row in
            try RemovedItem.Kind(rawValue: row.text("kind")).map { RemovedItem.ID($0, try row.id("item_id")) }
        })
        self.db = db
        self.mediaPolicy = mediaPolicy
        self.projectID = projectID
        self.supportingTheme = supportingTheme
        schemas = try Dictionary(uniqueKeysWithValues: Self.tables.map { table in
            let columns = try db.query("PRAGMA table_info(\(table))").map {
                try Column(name: $0.text("name"), kind: $0.text("type"), primaryOrder: $0.int("pk"))
            }
            var keys: [Int64: [ForeignKey]] = [:]
            for row in try db.query("PRAGMA foreign_key_list(\(table))") {
                let fk = try ForeignKey(table: row.text("table"), from: row.text("from"), to: row.text("to"))
                guard Self.tables.contains(fk.table) else {
                    throw PersistenceError.invalid("Unsupported portable table relation \(table) to \(fk.table)")
                }
                keys[try row.int("id"), default: []].append(fk)
            }
            return (table, Schema(columns: columns, foreignKeys: keys.values.map { $0 }))
        })
    }

    private func key(for row: [SQLValue]) throws -> String {
        try row.map {
            if let value = $0.string { return value }
            if let value = $0.integer { return String(value) }
            throw PersistenceError.corrupt("Portable record is missing its identity")
        }.joined(separator: "\u{0}")
    }

    private mutating func include(_ row: SQLRow, table: String) throws {
        guard let schema = schemas[table] else { throw PersistenceError.invalid("Unknown portable table") }
        let identity = try key(for: schema.primaryKey.map { row[$0.name] })
        if data[table]?[identity] != nil { return }
        guard pending.count < 250_000 else { throw PersistenceError.invalid("Portable entity closure exceeds row budget") }
        var portable = row
        if table == "projects", row["id"].id != projectID {
            // Supporting projects preserve evidence foreign keys and remain outside the project browser.
            var columns = row.columns
            columns["deleted_at"] = row["created_at"]
            columns["active_reference_selection_version_id"] = .null
            if let supportingTheme {
                columns["name"] = .text("Supporting theme evidence")
                columns["theme_id"] = .uuid(supportingTheme.id)
                columns["theme_version_id"] = .uuid(supportingTheme.version)
            }
            portable = SQLRow(columns: columns)
        }
        let gone: RemovedItem.ID? = switch table {
        case "clip_instances": RemovedItem.ID(.clip, try row.id("id"))
        case "grade_versions": RemovedItem.ID(.version, try row.id("id"))
        default: nil
        }
        if let gone, removed.contains(gone) {
            // The other library hides it from the start.
            let note = SQLRow(columns: ["kind": .text(gone.kind.rawValue), "item_id": .uuid(gone.item),
                                        "removed_at": row["created_at"], "emptied_at": row["created_at"]])
            data["removals", default: [:]]["\(gone.kind.rawValue)\u{0}\(gone.item.uuidString.lowercased())"] =
                try Self.encode(note, schema: self.schema(for: "removals"))
        }
        if table == "clip_instances", portable["project_id"].id != projectID || gone.map(removed.contains) == true {
            var columns = portable.columns
            columns["working_grade_version_id"] = .null
            columns["accepted_grade_version_id"] = .null
            columns["accepted_feedback_id"] = .null
            portable = SQLRow(columns: columns)
        }
        data[table, default: [:]][identity] = try Self.encode(portable, schema: schema)
        pending.append((table, portable))
    }

    mutating func start(table: String, sql: String, values: [SQLValue]) throws {
        for row in try db.query(sql, values) { try include(row, table: table) }
    }

    private mutating func select(_ table: String, by field: String, _ value: SQLValue) throws {
        try start(table: table, sql: "SELECT * FROM \(table) WHERE \(field)=?", values: [value])
    }

    mutating func complete(gradeDependencies: (UUID) throws -> (maskDigests: Set<String>, unlockEvent: UUID?),
                           maskReviewEvent: (SQLRow) throws -> UUID?, parentVersion: (UUID) throws -> UUID?,
                           concernsRemoved: (SQLRow) throws -> Bool) throws {
        var cursor = 0
        while cursor < pending.count {
            let table = pending[cursor].0
            var row = pending[cursor].1
            cursor += 1
            if table == "grade_versions" {
                var columns = row.columns
                columns["parent_id"] = .uuid(try parentVersion(row.id("id")))
                row = SQLRow(columns: columns)
                data[table, default: [:]][try key(for: schema(for: table).primaryKey.map { row[$0.name] })] =
                    try Self.encode(row, schema: schema(for: table))
            }
            let schema = try schema(for: table)
            for link in schema.foreignKeys {
                guard let first = link.first else { continue }
                let values = link.map { row[$0.from] }
                guard values.allSatisfy({ $0.string != nil || $0.integer != nil }) else { continue }
                let predicates = link.map { "\($0.to)=?" }.joined(separator: " AND ")
                let parents = try db.query("SELECT * FROM \(first.table) WHERE \(predicates)", values)
                guard parents.count == 1, let parent = parents.first else {
                    throw PersistenceError.corrupt("Broken portable entity dependency in \(table)")
                }
                try include(parent, table: first.table)
            }
            switch table {
            case "projects" where row["id"].id == projectID:
                try start(table: "clip_instances", sql: """
                    SELECT * FROM clip_instances WHERE project_id=? AND \(ProjectCoordinator.notRemoved(.clip, "clip_instances.id"))
                    """, values: [row["id"]])
                try select("reference_asset_members", by: "project_id", row["id"])
                try select("reference_selection_versions", by: "project_id", row["id"])
                try start(table: "feedback_events", sql: """
                    SELECT * FROM feedback_events WHERE project_id=? AND \(ProjectCoordinator.notRemoved(.clip, "feedback_events.clip_instance_id"))
                        AND \(ProjectCoordinator.notRemoved(.version, "feedback_events.grade_version_id"))
                    """, values: [row["id"]])
                for event in try db.query("SELECT * FROM project_events WHERE project_id=?", [row["id"]]) where try !concernsRemoved(event) {
                    try include(event, table: "project_events")
                }
            case "clip_instances" where try row["project_id"].id == projectID && !removed.contains(RemovedItem.ID(.clip, row.id("id"))):
                try select("clip_mapping_versions", by: "clip_instance_id", row["id"])
                try start(table: "grade_versions", sql: """
                    SELECT * FROM grade_versions WHERE clip_instance_id=? AND \(ProjectCoordinator.notRemoved(.version, "grade_versions.id"))
                    """, values: [row["id"]])
                try select("regions", by: "clip_instance_id", row["id"])
            case "grade_versions":
                let dependencies = try gradeDependencies(row.id("id"))
                if let id = dependencies.unlockEvent { try select("project_events", by: "id", .uuid(id)) }
                for digest in dependencies.maskDigests {
                    try start(table: "regions", sql: """
                        SELECT g.* FROM regions g JOIN mask_revisions r ON g.mask_track_id=r.mask_track_id
                        WHERE g.clip_instance_id=? AND r.manifest_sha256=?
                        """, values: [row["clip_instance_id"], .text(digest)])
                    try select("mask_revisions", by: "manifest_sha256", .text(digest))
                }
            case "mask_tracks":
                try select("mask_revisions", by: "mask_track_id", row["id"])
            case "mask_revisions":
                if let reviewID = try maskReviewEvent(row) { try select("project_events", by: "id", .uuid(reviewID)) }
            case "source_assets":
                try select("shots", by: "source_asset_id", row["id"])
            case "theme_versions":
                try select("theme_example_members", by: "theme_version_id", row["id"])
                try select("theme_feedback_members", by: "theme_version_id", row["id"])
                try select("theme_rule_members", by: "theme_version_id", row["id"])
            case "reference_selection_versions":
                try select("reference_selection_members", by: "selection_version_id", row["id"])
            case "feedback_events":
                try select("comparisons", by: "feedback_event_id", row["id"])
                try select("feedback_revocations", by: "revocation_event_id", row["id"])
            case "blob_records":
                let sql = "SELECT * FROM blob_edges WHERE parent_sha256=?" +
                    (mediaPolicy == .linked ? " AND role<>'managed_original'" :
                        " AND (role<>'managed_original' OR child_sha256 IN (SELECT sha256 FROM available_blob_records))")
                try start(table: "blob_edges", sql: sql, values: [row["sha256"]])
            default:
                break
            }
        }
    }

    func schema(for table: String) throws -> Schema {
        guard let schema = schemas[table] else { throw PersistenceError.invalid("Unknown portable table \(table)") }
        return schema
    }

    func wireTables() -> [String: WireValue] {
        data.mapValues { set in
            .array(set.sorted { $0.key < $1.key }.map { .object($0.value) })
        }
    }

    func rows(_ table: String) -> [[String: WireValue]] {
        Array(data[table, default: [:]].values)
    }

    static func encode(_ row: SQLRow, schema: Schema) throws -> [String: WireValue] {
        var encoded: [String: WireValue] = [:]
        for column in schema.columns {
            let value: WireValue
            switch row[column.name] {
            case let .text(text): value = .string(text)
            case let .int(number): value = .string(String(number))
            case .null: value = .null
            case .blob: throw PersistenceError.invalid("Portable rows cannot contain SQLite BLOBs")
            }
            encoded[column.name] = value
        }
        return encoded
    }

    func bind(_ row: [String: WireValue], schema: Schema) throws -> [SQLValue] {
        guard Set(row.keys) == Set(schema.columns.map(\.name)) else {
            throw PersistenceError.invalid("Portable row fields differ from the schema")
        }
        return try schema.columns.map { column in
            guard let field = row[column.name] else { throw PersistenceError.invalid("Missing portable field") }
            if case .null = field { return .null }
            guard let value = field.stringValue else { throw PersistenceError.invalid("Invalid portable field type") }
            if column.kind == "TEXT" { return .text(value) }
            guard column.kind == "INTEGER", let number = Int64(value), String(number) == value else {
                throw PersistenceError.invalid("Invalid canonical portable integer in \(column.name)")
            }
            return .int(number)
        }
    }

    func insert(_ row: [String: WireValue], into table: String) throws {
        let schema = try schema(for: table)
        let ordered = try bind(row, schema: schema)
        let values = Dictionary(uniqueKeysWithValues: zip(schema.columns.map(\.name), ordered))
        let predicates = schema.primaryKey.map { "\($0.name)=?" }.joined(separator: " AND ")
        let identity = schema.primaryKey.map { values[$0.name] ?? .null }
        if let existing = try db.query("SELECT * FROM \(table) WHERE \(predicates)", identity).first {
            if table == "blob_records", existing["byte_length"].integer == values["byte_length"]?.integer {
                // A verified digest may already be used locally under a different role.
                return
            }
            if table == "removals" { return }
            guard try CanonicalJSON.encode(Self.encode(existing, schema: schema)) == CanonicalJSON.encode(row) else {
                throw PersistenceError.conflict("BUNDLE_ID_COLLISION in \(table)")
            }
            return
        }
        let columns = schema.columns.map(\.name).joined(separator: ",")
        let marks = Array(repeating: "?", count: schema.columns.count).joined(separator: ",")
        try db.execute("INSERT INTO \(table)(\(columns)) VALUES(\(marks))", ordered)
    }
}
