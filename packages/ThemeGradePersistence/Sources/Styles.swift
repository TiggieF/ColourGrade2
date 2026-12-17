import Foundation
import ThemeGradeContracts

/// A named look that can be used on any photo in the library (N17).
public struct StyleRecord: Identifiable, Equatable, Sendable {
    /// What the app needs besides the colour table. Persistence stores it without reading it.
    public struct Details: Codable, Equatable, Sendable {
        /// Where the style came from: "picture" or "grade".
        public var origin: String
        /// How the before side started, and the version of the measurement. Empty when it is unknown.
        public var start: [Double]
        public var startVersion: String
        /// The check on parts the style was not learned from, when there was one.
        public var differenceBefore: Double?
        public var differenceAfter: Double?

        public init(origin: String, start: [Double], startVersion: String,
                    differenceBefore: Double? = nil, differenceAfter: Double? = nil) {
            self.origin = origin
            self.start = start
            self.startVersion = startVersion
            self.differenceBefore = differenceBefore
            self.differenceAfter = differenceAfter
        }

        enum CodingKeys: String, CodingKey {
            case origin, start
            case startVersion = "start_version"
            case differenceBefore = "difference_before"
            case differenceAfter = "difference_after"
        }
    }

    public let id: UUID
    public let name: String
    /// The stored LUT manifest. Its table is a dependency of the manifest.
    public let lutSHA256: String
    public let thumbnailSHA256: String
    public let details: Details
    public let createdAt: String
}

extension ProjectCoordinator {
    private static let styleColumns = "id,name,lut_sha256,thumbnail_sha256,details,created_at"

    /// Every style that has not been removed, oldest first.
    public func styles() throws -> [StyleRecord] {
        try locked {
            try db.query("SELECT \(Self.styleColumns) FROM styles WHERE removed_at IS NULL ORDER BY created_at,id").map(Self.style)
        }
    }

    public func style(id: UUID) throws -> StyleRecord {
        try locked {
            try Self.style(required("SELECT \(Self.styleColumns) FROM styles WHERE id=? AND removed_at IS NULL",
                                    [.uuid(id)], label: "Style"))
        }
    }

    /// Adds a style whose LUT manifest and thumbnail are already stored.
    @discardableResult
    public func saveStyle(name: String, lutSHA256: String, thumbnailSHA256: String,
                          details: StyleRecord.Details, id: UUID = UUIDv7.make()) throws -> StyleRecord {
        let name = try Self.validatedName(name, max: 80)
        try Self.validateID(id)
        guard details.start.allSatisfy(\.isFinite), details.start.count <= 64 else {
            throw PersistenceError.invalid("Invalid style measurements")
        }
        let json = String(decoding: try CanonicalJSON.encode(details), as: UTF8.self)
        return try locked {
            _ = try artifact(digest: lutSHA256)
            _ = try artifact(digest: thumbnailSHA256)
            try db.transaction {
                try requireUnusedStyleName(name, except: nil)
                try db.execute("INSERT INTO styles(\(Self.styleColumns)) VALUES(?,?,?,?,?,?)",
                               [.uuid(id), .text(name), .text(lutSHA256), .text(thumbnailSHA256), .text(json), .text(Self.timestamp())])
            }
            return try style(id: id)
        }
    }

    @discardableResult
    public func renameStyle(id: UUID, name: String) throws -> StyleRecord {
        let name = try Self.validatedName(name, max: 80)
        return try locked {
            try db.transaction {
                _ = try style(id: id)
                try requireUnusedStyleName(name, except: id)
                try db.execute("UPDATE styles SET name=? WHERE id=?", [.text(name), .uuid(id)])
            }
            return try style(id: id)
        }
    }

    /// Takes a style out of the list. Photos that use it keep it, because their grades refer to its table directly.
    public func removeStyle(id: UUID) throws {
        try locked {
            try db.transaction {
                _ = try style(id: id)
                let now = Self.timestamp()
                try db.execute("UPDATE styles SET removed_at=? WHERE id=?", [.text(now), .uuid(id)])
                try markRemoved(.style, id, at: now)
            }
        }
    }

    /// Two styles with the same name could not be told apart in the list.
    private func requireUnusedStyleName(_ name: String, except id: UUID?) throws {
        let taken = try styles().contains { $0.id != id && $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
        if taken { throw PersistenceError.conflict("A style called “\(name)” already exists. Choose another name") }
    }

    private static func style(_ row: SQLRow) throws -> StyleRecord {
        try StyleRecord(id: row.id("id"), name: row.text("name"), lutSHA256: row.text("lut_sha256"),
                        thumbnailSHA256: row.text("thumbnail_sha256"),
                        details: CanonicalJSON.decode(StyleRecord.Details.self, from: Data(row.text("details").utf8)),
                        createdAt: row.text("created_at"))
    }
}
