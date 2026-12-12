import Foundation
import SQLite3

/// Typed SQLite value wrapper.
public enum SQLValue: Equatable, Sendable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public static func from(_ any: Any?) -> SQLValue {
        guard let value = any else { return .null }
        if value is NSNull { return .null }
        if let v = value as? SQLValue {
            if case .double(let d) = v, !d.isFinite {
                return .double(0.0)
            }
            return v
        }
        if let v = value as? Int { return .int(Int64(v)) }
        if let v = value as? Int64 { return .int(v) }
        if let v = value as? Int32 { return .int(Int64(v)) }
        if let v = value as? UInt64 { return .int(Int64(bitPattern: v)) }
        if let v = value as? UInt32 { return .int(Int64(v)) }
        if let v = value as? Bool { return .int(v ? 1 : 0) }
        if let v = value as? Double { return .double(v.isFinite ? v : 0.0) }
        if let v = value as? Float {
            let d = Double(v)
            return .double(d.isFinite ? d : 0.0)
        }
        if let v = value as? String { return .text(v) }
        if let v = value as? Data { return .blob(v) }
        if let v = value as? Date {
            let ts = v.timeIntervalSince1970
            return .double(ts.isFinite ? ts : 0.0)
        }
        return .text(String(describing: value))
    }

    public var intValue: Int? {
        switch self {
        case .int(let v): return Int(v)
        case .double(let v):
            guard v.isFinite, v >= Double(Int.min), v < Double(Int.max) else { return nil }
            return Int(v)
        case .text(let s): return Int(s)
        default: return nil
        }
    }

    public var int64Value: Int64? {
        switch self {
        case .int(let v): return v
        case .double(let v):
            guard v.isFinite, v >= Double(Int64.min), v < Double(Int64.max) else { return nil }
            return Int64(v)
        case .text(let s): return Int64(s)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v): return Double(v)
        case .text(let s): return Double(s)
        default: return nil
        }
    }

    public var stringValue: String? {
        switch self {
        case .text(let s): return s
        case .int(let v): return String(v)
        case .double(let v): return String(v)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .int(let v): return v != 0
        case .double(let v): return v.isFinite && v != 0
        case .text(let s): return s == "1" || s.lowercased() == "true"
        default: return nil
        }
    }

    public var dataValue: Data? {
        if case .blob(let d) = self { return d }
        return nil
    }
}

/// A single result row returned by `Database.query`.
public struct SQLRow: Sendable {
    public let values: [String: SQLValue]

    public init(values: [String: SQLValue]) {
        self.values = values
    }

    public subscript(_ column: String) -> SQLValue? {
        values[column]
    }

    public func int(_ column: String) -> Int? { values[column]?.intValue }
    public func int64(_ column: String) -> Int64? { values[column]?.int64Value }
    public func double(_ column: String) -> Double? { values[column]?.doubleValue }
    public func string(_ column: String) -> String? { values[column]?.stringValue }
    public func bool(_ column: String) -> Bool? { values[column]?.boolValue }
    public func data(_ column: String) -> Data? { values[column]?.dataValue }
}

/// Errors thrown by `Database`.
public enum DatabaseError: LocalizedError {
    case openFailed(String)
    case prepareFailed(String, sql: String)
    case stepFailed(String, sql: String)
    case closed

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "SQLite open failed: \(msg)"
        case .prepareFailed(let msg, let sql): return "SQLite prepare failed: \(msg) [SQL: \(sql)]"
        case .stepFailed(let msg, let sql): return "SQLite step failed: \(msg) [SQL: \(sql)]"
        case .closed: return "SQLite database is closed"
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Thread-safe SQLite3 WAL wrapper storing kkTool's persistent data at `~/.kktool/kktool.db`.
public final class Database: @unchecked Sendable {
    public static let shared: Database = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".kktool", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbPath = dir.appendingPathComponent("kktool.db").path
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try Database(path: dbPath)
            } catch {
                lastError = error
                if attempt < 2 {
                    Thread.sleep(forTimeInterval: 0.1)
                }
            }
        }
        fputs("[kkTool][Database] Falling back to in-memory DB after 3 attempts: \(String(describing: lastError))\n", stderr)
        return try! Database(path: ":memory:")
    }()

    private static let emptyBlobDummy: UInt8 = 0

    public let path: String
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var transactionDepth: Int = 0

    public init(path: String) throws {
        self.path = path
        if path != ":memory:" {
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let errMsg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error (\(rc))"
            if let h = handle { sqlite3_close(h) }
            throw DatabaseError.openFailed(errMsg)
        }
        self.db = opened

        try configurePragmas()
        try runMigrations()
    }

    deinit {
        close()
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        if let handle = db {
            sqlite3_close_v2(handle)
            db = nil
            transactionDepth = 0
        }
    }

    private func configurePragmas() throws {
        try executeRaw("PRAGMA busy_timeout = 5000;")
        try executeRaw("PRAGMA journal_mode = WAL;")
        try executeRaw("PRAGMA synchronous = NORMAL;")
        try executeRaw("PRAGMA foreign_keys = ON;")
        try executeRaw("PRAGMA temp_store = MEMORY;")
    }

    /// Execute a multi-statement SQL script without bound parameters.
    public func executeRaw(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = db else { throw DatabaseError.closed }
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &errPtr)
        if rc != SQLITE_OK {
            let msg = errPtr.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
            sqlite3_free(errPtr)
            throw DatabaseError.stepFailed(msg, sql: sql)
        }
    }

    /// Execute a parameterized statement (INSERT / UPDATE / DELETE / DDL).
    /// Returns `sqlite3_last_insert_rowid`.
    @discardableResult
    public func execute(_ sql: String, params: [Any?] = []) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = db else { throw DatabaseError.closed }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            let msg = String(cString: sqlite3_errmsg(handle))
            throw DatabaseError.prepareFailed(msg, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        try bind(params: params, to: statement, handle: handle, sql: sql)

        let rc = sqlite3_step(statement)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            let msg = String(cString: sqlite3_errmsg(handle))
            throw DatabaseError.stepFailed(msg, sql: sql)
        }
        return sqlite3_last_insert_rowid(handle)
    }

    /// Query rows using parameterized SQL.
    public func query(_ sql: String, params: [Any?] = []) throws -> [SQLRow] {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = db else { throw DatabaseError.closed }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let statement = stmt else {
            let msg = String(cString: sqlite3_errmsg(handle))
            throw DatabaseError.prepareFailed(msg, sql: sql)
        }
        defer { sqlite3_finalize(statement) }

        try bind(params: params, to: statement, handle: handle, sql: sql)

        let colCount = sqlite3_column_count(statement)
        let colNames: [String] = (0..<colCount).map { idx in
            sqlite3_column_name(statement, idx).map { String(cString: $0) } ?? "col_\(idx)"
        }

        var rows: [SQLRow] = []
        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                var dict: [String: SQLValue] = [:]
                dict.reserveCapacity(Int(colCount))
                for i in 0..<colCount {
                    let name = colNames[Int(i)]
                    switch sqlite3_column_type(statement, i) {
                    case SQLITE_NULL:
                        dict[name] = .null
                    case SQLITE_INTEGER:
                        dict[name] = .int(sqlite3_column_int64(statement, i))
                    case SQLITE_FLOAT:
                        dict[name] = .double(sqlite3_column_double(statement, i))
                    case SQLITE_TEXT:
                        if let ptr = sqlite3_column_text(statement, i) {
                            let len = Int(sqlite3_column_bytes(statement, i))
                            let data = Data(bytes: ptr, count: len)
                            dict[name] = .text(String(decoding: data, as: UTF8.self))
                        } else {
                            dict[name] = .text("")
                        }
                    case SQLITE_BLOB:
                        let len = Int(sqlite3_column_bytes(statement, i))
                        if len > 0, let ptr = sqlite3_column_blob(statement, i) {
                            dict[name] = .blob(Data(bytes: ptr, count: len))
                        } else {
                            dict[name] = .blob(Data())
                        }
                    default:
                        dict[name] = .null
                    }
                }
                rows.append(SQLRow(values: dict))
            } else if rc == SQLITE_DONE {
                break
            } else {
                let msg = String(cString: sqlite3_errmsg(handle))
                throw DatabaseError.stepFailed(msg, sql: sql)
            }
        }
        return rows
    }

    /// Query a single optional row.
    public func queryOne(_ sql: String, params: [Any?] = []) throws -> SQLRow? {
        try query(sql, params: params).first
    }

    /// Execute a block atomically inside a SQLite transaction.
    /// Supports nested re-entrant calls on the same thread via `SAVEPOINT`.
    @discardableResult
    public func inTransaction<T>(_ block: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }

        let depth = transactionDepth
        if depth == 0 {
            try executeRaw("BEGIN IMMEDIATE TRANSACTION;")
            transactionDepth = 1
            do {
                let result = try block()
                transactionDepth = 0
                try executeRaw("COMMIT;")
                return result
            } catch {
                transactionDepth = 0
                try? executeRaw("ROLLBACK;")
                throw error
            }
        } else {
            let spName = "sp_\(depth)"
            try executeRaw("SAVEPOINT \(spName);")
            transactionDepth = depth + 1
            do {
                let result = try block()
                transactionDepth = depth
                try executeRaw("RELEASE SAVEPOINT \(spName);")
                return result
            } catch {
                transactionDepth = depth
                try? executeRaw("ROLLBACK TO SAVEPOINT \(spName);")
                try? executeRaw("RELEASE SAVEPOINT \(spName);")
                throw error
            }
        }
    }

    private func bind(params: [Any?], to stmt: OpaquePointer, handle: OpaquePointer, sql: String) throws {
        for (idx, raw) in params.enumerated() {
            let pos = Int32(idx + 1)
            let val = SQLValue.from(raw)
            let rc: Int32
            switch val {
            case .null:
                rc = sqlite3_bind_null(stmt, pos)
            case .int(let v):
                rc = sqlite3_bind_int64(stmt, pos, v)
            case .double(let v):
                // Guard NaN / Infinity (SQLite converts NaN to NULL, violating NOT NULL constraints)
                let safeDouble = v.isFinite ? v : 0.0
                rc = sqlite3_bind_double(stmt, pos, safeDouble)
            case .text(let s):
                let utf8 = Array(s.utf8)
                if utf8.isEmpty {
                    var emptyChar: CChar = 0
                    rc = sqlite3_bind_text(stmt, pos, &emptyChar, 0, SQLITE_TRANSIENT)
                } else {
                    rc = utf8.withUnsafeBytes { rawBuf in
                        let ptr = rawBuf.baseAddress?.assumingMemoryBound(to: CChar.self)
                        return sqlite3_bind_text(stmt, pos, ptr, Int32(utf8.count), SQLITE_TRANSIENT)
                    }
                }
            case .blob(let d):
                if d.isEmpty {
                    rc = withUnsafePointer(to: Self.emptyBlobDummy) { ptr in
                        sqlite3_bind_blob(stmt, pos, UnsafeRawPointer(ptr), 0, SQLITE_TRANSIENT)
                    }
                } else {
                    rc = d.withUnsafeBytes { rawBuf in
                        sqlite3_bind_blob(stmt, pos, rawBuf.baseAddress, Int32(d.count), SQLITE_TRANSIENT)
                    }
                }
            }
            if rc != SQLITE_OK {
                let msg = String(cString: sqlite3_errmsg(handle))
                throw DatabaseError.prepareFailed("Bind failed at index \(pos): \(msg)", sql: sql)
            }
        }
    }

    // MARK: - Schema Migrations

    private func runMigrations() throws {
        let currentVersion = try queryOne("PRAGMA user_version;")?.int("user_version") ?? 0
        if currentVersion < 1 {
            try inTransaction {
                try executeRaw("""
                CREATE TABLE IF NOT EXISTS usage_sessions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    start_ts REAL NOT NULL,
                    end_ts REAL NOT NULL,
                    day_key TEXT NOT NULL,
                    app_bundle_id TEXT NOT NULL,
                    app_name TEXT NOT NULL,
                    window_title TEXT NOT NULL DEFAULT '',
                    domain TEXT NOT NULL DEFAULT '',
                    category TEXT NOT NULL DEFAULT 'other',
                    mode TEXT NOT NULL DEFAULT 'active' CHECK(mode IN ('active', 'media'))
                );
                CREATE INDEX IF NOT EXISTS idx_usage_day_key ON usage_sessions(day_key);
                CREATE INDEX IF NOT EXISTS idx_usage_start_ts ON usage_sessions(start_ts);
                CREATE INDEX IF NOT EXISTS idx_usage_bundle ON usage_sessions(app_bundle_id);

                CREATE TABLE IF NOT EXISTS clipboard_items (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    content_type TEXT NOT NULL,
                    text_content TEXT NOT NULL DEFAULT '',
                    image_path TEXT,
                    file_paths TEXT,
                    source_app TEXT NOT NULL DEFAULT '',
                    created_ts REAL NOT NULL,
                    is_pinned INTEGER NOT NULL DEFAULT 0,
                    snippet_title TEXT,
                    hash TEXT NOT NULL UNIQUE
                );
                CREATE INDEX IF NOT EXISTS idx_clipboard_created ON clipboard_items(created_ts DESC);
                CREATE INDEX IF NOT EXISTS idx_clipboard_pinned ON clipboard_items(is_pinned, created_ts DESC);

                CREATE VIRTUAL TABLE IF NOT EXISTS clipboard_fts USING fts5(
                    text_content,
                    snippet_title,
                    source_app,
                    content='clipboard_items',
                    content_rowid='id',
                    tokenize='unicode61'
                );

                CREATE TRIGGER IF NOT EXISTS clipboard_ai AFTER INSERT ON clipboard_items BEGIN
                    INSERT INTO clipboard_fts(rowid, text_content, snippet_title, source_app)
                    VALUES (new.id, new.text_content, COALESCE(new.snippet_title, ''), new.source_app);
                END;

                CREATE TRIGGER IF NOT EXISTS clipboard_ad AFTER DELETE ON clipboard_items BEGIN
                    INSERT INTO clipboard_fts(clipboard_fts, rowid, text_content, snippet_title, source_app)
                    VALUES ('delete', old.id, old.text_content, COALESCE(old.snippet_title, ''), old.source_app);
                END;

                CREATE TRIGGER IF NOT EXISTS clipboard_au AFTER UPDATE ON clipboard_items BEGIN
                    INSERT INTO clipboard_fts(clipboard_fts, rowid, text_content, snippet_title, source_app)
                    VALUES ('delete', old.id, old.text_content, COALESCE(old.snippet_title, ''), old.source_app);
                    INSERT INTO clipboard_fts(rowid, text_content, snippet_title, source_app)
                    VALUES (new.id, new.text_content, COALESCE(new.snippet_title, ''), new.source_app);
                END;

                CREATE TABLE IF NOT EXISTS wol_devices (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    mac_address TEXT NOT NULL UNIQUE,
                    broadcast_ip TEXT NOT NULL DEFAULT '255.255.255.255',
                    port INTEGER NOT NULL DEFAULT 9,
                    host_ip TEXT,
                    created_ts REAL NOT NULL
                );

                CREATE TABLE IF NOT EXISTS net_daily_traffic (
                    day_key TEXT PRIMARY KEY,
                    rx_bytes INTEGER NOT NULL DEFAULT 0,
                    tx_bytes INTEGER NOT NULL DEFAULT 0,
                    updated_ts REAL NOT NULL
                );

                PRAGMA user_version = 1;
                """)
            }
        }
    }
}
