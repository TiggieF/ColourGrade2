import CSQLite
import Darwin
import Foundation

enum SQLValue {
    case text(String), int(Int64), blob(Data), null

    var string: String? {
        if case let .text(value) = self { return value }
        return nil
    }

    var integer: Int64? {
        if case let .int(value) = self { return value }
        return nil
    }

    var data: Data? {
        if case let .blob(value) = self { return value }
        return nil
    }

    var id: UUID? { string.flatMap(UUID.init(uuidString:)) }

    static func uuid(_ value: UUID?) -> SQLValue {
        value.map { .text($0.uuidString.lowercased()) } ?? .null
    }

    static func revision(_ value: Int64?) -> SQLValue {
        value.map(SQLValue.int) ?? .null
    }
}

struct SQLRow {
    let columns: [String: SQLValue]

    subscript(_ key: String) -> SQLValue { columns[key] ?? .null }

    func text(_ key: String) throws -> String {
        guard let result = self[key].string else { throw PersistenceError.corrupt("Missing text column \(key)") }
        return result
    }

    func id(_ key: String) throws -> UUID {
        guard let result = self[key].id else { throw PersistenceError.corrupt("Invalid UUID column \(key)") }
        return result
    }

    func int(_ key: String) throws -> Int64 {
        guard let result = self[key].integer else { throw PersistenceError.corrupt("Missing integer column \(key)") }
        return result
    }
}

final class SQLiteConnection {
    let handle: OpaquePointer
    private var commitActions: [() -> Void] = []
    private var transient: sqlite3_destructor_type { unsafeBitCast(-1, to: sqlite3_destructor_type.self) }

    init(url: URL, readOnly: Bool = false) throws {
        var connection: OpaquePointer?
        let mode = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else {
            throw PersistenceError.database("The database directory is unavailable")
        }
        defer { free(parent) }
        let path = String(cString: parent) + "/" + url.lastPathComponent
        let status = sqlite3_open_v2(path, &connection, mode | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
        guard status == SQLITE_OK, let connection else {
            let description = connection.map { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open SQLite"
            if let connection { sqlite3_close_v2(connection) }
            throw PersistenceError.database(description)
        }
        handle = connection
        sqlite3_extended_result_codes(handle, 1)
    }

    deinit { sqlite3_close_v2(handle) }

    private func failure(_ status: Int32) -> PersistenceError {
        let description = String(cString: sqlite3_errmsg(handle))
        if status & 0xff == SQLITE_FULL { return .diskFull }
        return .database(description)
    }

    func script(_ sql: String) throws {
        let status = sqlite3_exec(handle, sql, nil, nil, nil)
        guard status == SQLITE_OK else { throw failure(status) }
    }

    private func prepare(_ sql: String, _ values: [SQLValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else { throw failure(status) }
        do {
            guard sqlite3_bind_parameter_count(statement) == values.count else {
                throw PersistenceError.database("Wrong number of SQL bindings")
            }
            for (offset, value) in values.enumerated() {
                let index = Int32(offset + 1)
                let bound: Int32
                switch value {
                case let .text(text):
                    bound = text.withCString { sqlite3_bind_text(statement, index, $0, Int32(text.utf8.count), transient) }
                case let .int(integer): bound = sqlite3_bind_int64(statement, index, integer)
                case let .blob(data):
                    if data.isEmpty {
                        bound = sqlite3_bind_zeroblob(statement, index, 0)
                    } else {
                        bound = data.withUnsafeBytes {
                            sqlite3_bind_blob64(statement, index, $0.baseAddress, UInt64($0.count), transient)
                        }
                    }
                case .null: bound = sqlite3_bind_null(statement, index)
                }
                guard bound == SQLITE_OK else { throw failure(bound) }
            }
            return statement
        } catch {
            sqlite3_finalize(statement)
            throw error
        }
    }

    @discardableResult
    func execute(_ sql: String, _ values: [SQLValue] = []) throws -> Int {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        let status = sqlite3_step(statement)
        guard status == SQLITE_DONE else { throw failure(status) }
        return Int(sqlite3_changes(handle))
    }

    func query(_ sql: String, _ values: [SQLValue] = []) throws -> [SQLRow] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var rows: [SQLRow] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return rows }
            guard status == SQLITE_ROW else { throw failure(status) }
            var columns: [String: SQLValue] = [:]
            for index in 0..<sqlite3_column_count(statement) {
                let key = String(cString: sqlite3_column_name(statement, index))
                let count = Int(sqlite3_column_bytes(statement, index))
                switch sqlite3_column_type(statement, index) {
                case SQLITE_TEXT:
                    let bytes = UnsafeBufferPointer(start: sqlite3_column_text(statement, index), count: count)
                    columns[key] = .text(String(decoding: bytes, as: UTF8.self))
                case SQLITE_INTEGER: columns[key] = .int(sqlite3_column_int64(statement, index))
                case SQLITE_BLOB:
                    columns[key] = .blob(sqlite3_column_blob(statement, index).map { Data(bytes: $0, count: count) } ?? Data())
                default: columns[key] = .null
                }
            }
            rows.append(SQLRow(columns: columns))
        }
    }

    /// Match the lifetime of in-memory resources to the durable transaction.
    func afterCommit(_ action: @escaping () -> Void) {
        precondition(sqlite3_get_autocommit(handle) == 0)
        commitActions.append(action)
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try script("BEGIN IMMEDIATE")
        defer { commitActions.removeAll() }
        do {
            let result = try body()
            try script("COMMIT")
            for action in commitActions { action() }
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    func verify() throws {
        guard try query("PRAGMA quick_check").first?["quick_check"].string == "ok",
              try query("PRAGMA foreign_key_check").isEmpty else {
            throw PersistenceError.corrupt("Database integrity check failed")
        }
    }

    func backup(to destination: SQLiteConnection) throws {
        guard let backup = sqlite3_backup_init(destination.handle, "main", handle, "main") else {
            throw PersistenceError.database("Unable to initialize database backup")
        }
        let stepping = sqlite3_backup_step(backup, -1)
        let finishing = sqlite3_backup_finish(backup)
        guard stepping == SQLITE_DONE, finishing == SQLITE_OK else {
            throw destination.failure(finishing == SQLITE_OK ? stepping : finishing)
        }
        try destination.verify()
    }
}
