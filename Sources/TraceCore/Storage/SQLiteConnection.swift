import Foundation
import SQLite3

/// Errors raised by the lightweight SQLite3 wrapper.
public enum SQLiteError: Error, LocalizedError, Sendable {
    case openFailed(path: String, message: String)
    case prepareFailed(sql: String, message: String)
    case stepFailed(code: Int32, message: String)
    case bindFailed(index: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let path, let message):
            return "Failed to open SQLite database at \(path): \(message)"
        case .prepareFailed(let sql, let message):
            return "SQLite prepare error (\(message)) for query: \(sql)"
        case .stepFailed(let code, let message):
            return "SQLite step error (\(code)): \(message)"
        case .bindFailed(let index, let message):
            return "SQLite bind error at index \(index): \(message)"
        }
    }
}

/// Bindable SQLite parameter value.
public enum SQLiteValue: Sendable {
    case null
    case integer(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
}

/// Lightweight, zero-dependency, safe SQLite3 connection wrapper over macOS system `libsqlite3`.
/// Designed to be owned exclusively by a serial actor (`TraceDatabase`).
public final class SQLiteConnection {
    private var db: OpaquePointer?
    public let path: String

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(path: String) throws {
        self.path = path
        if path != ":memory:" {
            let dir = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            if let handle { sqlite3_close(handle) }
            throw SQLiteError.openFailed(path: path, message: msg)
        }
        self.db = opened
        sqlite3_busy_timeout(opened, 5_000)

        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA foreign_keys = ON;")
        try execute("PRAGMA temp_store = MEMORY;")
        try execute("PRAGMA cache_size = -16000;") // ~16 MB page cache
    }

    deinit {
        close()
    }

    public func close() {
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
    }

    public func execute(_ sql: String) throws {
        guard let db else { throw SQLiteError.stepFailed(code: SQLITE_MISUSE, message: "Database closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            sqlite3_free(errMsg)
            throw SQLiteError.stepFailed(code: rc, message: "\(msg) [SQL: \(sql)]")
        }
    }

    @discardableResult
    public func run(_ sql: String, bindings: [SQLiteValue] = []) throws -> Int64 {
        let stmt = try prepare(sql, bindings: bindings)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "Step error"
            throw SQLiteError.stepFailed(code: rc, message: msg)
        }
        return db.map { sqlite3_last_insert_rowid($0) } ?? 0
    }

    public func query<T>(_ sql: String, bindings: [SQLiteValue] = [], map: (SQLiteRow) -> T) throws -> [T] {
        let stmt = try prepare(sql, bindings: bindings)
        defer { sqlite3_finalize(stmt) }

        var results: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                results.append(map(SQLiteRow(statement: stmt)))
            } else if rc == SQLITE_DONE {
                break
            } else {
                let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "Query error"
                throw SQLiteError.stepFailed(code: rc, message: msg)
            }
        }
        return results
    }

    public func inTransaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let value = try body()
            try execute("COMMIT;")
            return value
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func prepare(_ sql: String, bindings: [SQLiteValue]) throws -> OpaquePointer {
        guard let db else { throw SQLiteError.stepFailed(code: SQLITE_MISUSE, message: "Database closed") }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let prepared = stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw SQLiteError.prepareFailed(sql: sql, message: msg)
        }

        for (offset, val) in bindings.enumerated() {
            let idx = Int32(offset + 1)
            let bindRC: Int32
            switch val {
            case .null:
                bindRC = sqlite3_bind_null(prepared, idx)
            case .integer(let v):
                bindRC = sqlite3_bind_int64(prepared, idx, v)
            case .double(let v):
                bindRC = sqlite3_bind_double(prepared, idx, v)
            case .text(let v):
                bindRC = sqlite3_bind_text(prepared, idx, v, -1, Self.sqliteTransient)
            case .blob(let data):
                if data.isEmpty {
                    bindRC = sqlite3_bind_blob(prepared, idx, nil, 0, Self.sqliteTransient)
                } else {
                    bindRC = data.withUnsafeBytes { ptr in
                        sqlite3_bind_blob(prepared, idx, ptr.baseAddress, Int32(data.count), Self.sqliteTransient)
                    }
                }
            }
            if bindRC != SQLITE_OK {
                let msg = String(cString: sqlite3_errmsg(db))
                sqlite3_finalize(prepared)
                throw SQLiteError.bindFailed(index: idx, message: msg)
            }
        }
        return prepared
    }
}

/// Read-only cursor view over a stepped SQLite row.
public struct SQLiteRow {
    private let stmt: OpaquePointer

    fileprivate init(statement: OpaquePointer) {
        self.stmt = statement
    }

    public func isNull(_ col: Int32) -> Bool {
        sqlite3_column_type(stmt, col) == SQLITE_NULL
    }

    public func int64(_ col: Int32) -> Int64 {
        sqlite3_column_int64(stmt, col)
    }

    public func optionalInt64(_ col: Int32) -> Int64? {
        isNull(col) ? nil : sqlite3_column_int64(stmt, col)
    }

    public func double(_ col: Int32) -> Double {
        sqlite3_column_double(stmt, col)
    }

    public func optionalDouble(_ col: Int32) -> Double? {
        isNull(col) ? nil : sqlite3_column_double(stmt, col)
    }

    public func string(_ col: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, col) else { return "" }
        return String(cString: cStr)
    }

    public func optionalString(_ col: Int32) -> String? {
        guard !isNull(col), let cStr = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: cStr)
    }

    public func optionalData(_ col: Int32) -> Data? {
        guard !isNull(col), let bytes = sqlite3_column_blob(stmt, col) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, col))
        return Data(bytes: bytes, count: count)
    }

    public func optionalDate(_ col: Int32) -> Date? {
        optionalDouble(col).map { Date(timeIntervalSince1970: $0) }
    }

    public func date(_ col: Int32) -> Date {
        Date(timeIntervalSince1970: double(col))
    }
}
