import Foundation
import SQLite3

public enum MimiDBError: Error, LocalizedError {
    case openFailed(String)
    case execFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case backupFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let m), .execFailed(let m), .prepareFailed(let m), .stepFailed(let m), .backupFailed(let m):
            return m
        }
    }
}

public enum SQLValue {
    case text(String)
    case int(Int64)
    case double(Double)
    case null
}

/// 线程安全本地 SQLite 数据库（兼容电脑版 27 张表，WAL 模式，支持事务回滚与备份恢复）
public final class MimiDatabase {
    public let path: String
    public let backupDirectory: URL
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public static func defaultURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("mimi.db")
    }

    public static func defaultBackupDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("backups", isDirectory: true)
    }

    public init(path: String? = nil, backupDir: URL? = nil) throws {
        let resolvedPath = path ?? Self.defaultURL().path
        self.path = resolvedPath
        self.backupDirectory = backupDir ?? Self.defaultBackupDirectory()

        if resolvedPath != ":memory:" {
            let parent = URL(fileURLWithPath: resolvedPath).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }

        var handle: OpaquePointer?
        if sqlite3_open_v2(resolvedPath, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            if let handle { sqlite3_close(handle) }
            throw MimiDBError.openFailed(msg)
        }
        self.db = handle

        try lock.withLock {
            if resolvedPath != ":memory:" {
                try execRaw("PRAGMA journal_mode=WAL;")
            }
            try execRaw("PRAGMA foreign_keys=ON;")
            try execRaw(MimiSchema.sql)
            try migrateDualAccountColumns()
            try migrateV3UpgradeColumns()
        }
    }

    private func migrateDualAccountColumns() throws {
        let migrations: [(table: String, column: String, def: String)] = [
            ("user_holdings", "account_type", "TEXT DEFAULT 'live'"),
            ("user_holdings", "buy_time", "TEXT DEFAULT '09:30:00'"),
            ("user_holdings", "deleted_at", "TEXT DEFAULT ''"),
            ("user_trade_actions", "account_type", "TEXT DEFAULT 'live'"),
            ("user_trade_actions", "trade_time", "TEXT DEFAULT '09:30:00'"),
            ("positions", "account_type", "TEXT DEFAULT 'paper'"),
            ("trades", "account_type", "TEXT DEFAULT 'paper'"),
            ("account", "account_type", "TEXT DEFAULT 'paper'"),
            ("holding_diagnosis_history", "account_type", "TEXT DEFAULT 'paper'")
        ]
        var backedUp = false
        for (tbl, col, def) in migrations {
            let cols = try query("PRAGMA table_info(\(tbl))").compactMap { $0["name"] as? String }
            if !cols.contains(col) {
                if !backedUp && path != ":memory:" {
                    let hasExisting = ((try? query("SELECT 1 FROM user_holdings LIMIT 1"))?.isEmpty == false)
                        || ((try? query("SELECT 1 FROM positions LIMIT 1"))?.isEmpty == false)
                        || ((try? query("SELECT 1 FROM account LIMIT 1"))?.isEmpty == false)
                    if hasExisting {
                        _ = try? backup(tag: "pre_dual_migration")
                    }
                    backedUp = true
                }
                try execRaw("ALTER TABLE \(tbl) ADD COLUMN \(col) \(def);")
            }
        }
        // 确保旧模拟数据归属 paper，不误迁至 live
        try? execRaw("UPDATE positions SET account_type='paper' WHERE account_type IS NULL OR account_type='';")
        try? execRaw("UPDATE trades SET account_type='paper' WHERE account_type IS NULL OR account_type='';")
        try? execRaw("UPDATE account SET account_type='paper' WHERE account_type IS NULL OR account_type='';")
    }

    private func migrateV3UpgradeColumns() throws {
        let migrations: [(table: String, column: String, def: String)] = [
            ("user_watchlist", "categories_json", "TEXT DEFAULT '[\"普通自选\"]'"),
            ("user_watchlist", "added_source", "TEXT DEFAULT '自选中心'"),
            ("user_watchlist", "added_at", "TEXT DEFAULT ''"),
            ("user_watchlist", "notes", "TEXT DEFAULT ''"),
            ("user_watchlist", "last_quant_score", "REAL DEFAULT 0"),
            ("stock_industry", "primary_industry", "TEXT DEFAULT ''"),
            ("stock_industry", "secondary_industry", "TEXT DEFAULT ''"),
            ("stock_industry", "concepts_json", "TEXT DEFAULT '[]'"),
            ("stock_industry", "source", "TEXT DEFAULT ''"),
            ("stock_industry", "updated_at", "TEXT DEFAULT ''")
        ]
        var backedUp = false
        for (tbl, col, def) in migrations {
            let cols = try query("PRAGMA table_info(\(tbl))").compactMap { $0["name"] as? String }
            if !cols.contains(col) {
                if !backedUp && path != ":memory:" {
                    let hasExisting = ((try? query("SELECT 1 FROM user_watchlist LIMIT 1"))?.isEmpty == false)
                        || ((try? query("SELECT 1 FROM stock_industry LIMIT 1"))?.isEmpty == false)
                    if hasExisting {
                        _ = try? backup(tag: "pre_v3_migration")
                    }
                    backedUp = true
                }
                try execRaw("ALTER TABLE \(tbl) ADD COLUMN \(col) \(def);")
            }
        }
        try? execRaw("UPDATE user_watchlist SET added_at=created_at WHERE (added_at IS NULL OR added_at='') AND created_at IS NOT NULL;")
        try? execRaw("UPDATE stock_industry SET primary_industry=industry WHERE (primary_industry IS NULL OR primary_industry='') AND industry IS NOT NULL;")
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
        lock.unlock()
    }

    public static func nowString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return f.string(from: Date())
    }

    // MARK: - 基础执行与事务
    private func execRaw(_ sql: String) throws {
        guard let db else { throw MimiDBError.openFailed("数据库未连接") }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQL 执行失败"
            sqlite3_free(errMsg)
            throw MimiDBError.execFailed(msg)
        }
    }

    public func execute(_ sql: String, params: [SQLValue] = []) throws {
        try lock.withLock {
            try executeInLock(sql, params: params)
        }
    }

    private func executeInLock(_ sql: String, params: [SQLValue]) throws {
        guard let db else { throw MimiDBError.openFailed("数据库未连接") }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            throw MimiDBError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        bind(params, to: stmt)
        let rc = sqlite3_step(stmt)
        if rc != SQLITE_DONE && rc != SQLITE_ROW {
            throw MimiDBError.stepFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    public func transaction(_ block: ((String, [SQLValue]) throws -> Void) throws -> Void) throws {
        try lock.withLock {
            try execRaw("BEGIN IMMEDIATE;")
            do {
                try block { sql, params in
                    try self.executeInLock(sql, params: params)
                }
                try execRaw("COMMIT;")
            } catch {
                try? execRaw("ROLLBACK;")
                throw error
            }
        }
    }

    public func query(_ sql: String, params: [SQLValue] = []) throws -> [[String: Any]] {
        try lock.withLock {
            guard let db else { throw MimiDBError.openFailed("数据库未连接") }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
                throw MimiDBError.prepareFailed(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            bind(params, to: stmt)

            let colCount = sqlite3_column_count(stmt)
            var rows: [[String: Any]] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                var row: [String: Any] = [:]
                for i in 0..<colCount {
                    let name = String(cString: sqlite3_column_name(stmt, i))
                    switch sqlite3_column_type(stmt, i) {
                    case SQLITE_INTEGER:
                        row[name] = sqlite3_column_int64(stmt, i)
                    case SQLITE_FLOAT:
                        row[name] = sqlite3_column_double(stmt, i)
                    case SQLITE_TEXT:
                        if let cStr = sqlite3_column_text(stmt, i) {
                            row[name] = String(cString: cStr)
                        }
                    default:
                        break
                    }
                }
                rows.append(row)
            }
            return rows
        }
    }

    private func bind(_ params: [SQLValue], to stmt: OpaquePointer?) {
        for (idx, val) in params.enumerated() {
            let pos = Int32(idx + 1)
            switch val {
            case .text(let s):
                sqlite3_bind_text(stmt, pos, (s as NSString).utf8String, -1, SQLITE_TRANSIENT)
            case .int(let v):
                sqlite3_bind_int64(stmt, pos, v)
            case .double(let d):
                if d.isFinite {
                    sqlite3_bind_double(stmt, pos, d)
                } else {
                    sqlite3_bind_null(stmt, pos)
                }
            case .null:
                sqlite3_bind_null(stmt, pos)
            }
        }
    }

    // MARK: - KV & 日志
    public func setKV(_ key: String, value: String) throws {
        try execute("INSERT OR REPLACE INTO kv(key,value,updated_at) VALUES(?,?,?)",
                    params: [.text(key), .text(value), .text(Self.nowString())])
    }

    public func getKV(_ key: String) throws -> String? {
        let rows = try query("SELECT value FROM kv WHERE key=?", params: [.text(key)])
        return rows.first?["value"] as? String
    }

    public func logEvent(_ message: String, level: String = "INFO") {
        try? execute("INSERT INTO events(ts,level,message) VALUES(?,?,?)",
                     params: [.text(Self.nowString()), .text(level), .text(message)])
    }

    public func logData(source: String, dataset: String, dataType: String, rows: Int, status: String, message: String = "") {
        let clipped = String(message.prefix(500))
        try? execute(
            "INSERT INTO data_log(fetched_at,source,dataset,data_type,rows,status,message) VALUES(?,?,?,?,?,?,?)",
            params: [.text(Self.nowString()), .text(source), .text(dataset), .text(dataType), .int(Int64(rows)), .text(status), .text(clipped)]
        )
    }

    // MARK: - 结构核查与统计
    public func listTables() throws -> [String] {
        let rows = try query("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name")
        return rows.compactMap { $0["name"] as? String }
    }

    public func listIndexes() throws -> [String] {
        let rows = try query("SELECT name FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_%' ORDER BY name")
        return rows.compactMap { $0["name"] as? String }
    }

    public func tableRowCounts() throws -> [(name: String, count: Int)] {
        let tables = try listTables()
        return try tables.map { tbl in
            let r = try query("SELECT COUNT(*) AS cnt FROM \(tbl)")
            let cnt = Int((r.first?["cnt"] as? Int64) ?? 0)
            return (tbl, cnt)
        }
    }

    // MARK: - 备份与恢复
    @discardableResult
    public func backup(tag: String = "manual", keep: Int = 15) throws -> URL? {
        guard path != ":memory:", let db else { return nil }
        try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        let dst = backupDirectory.appendingPathComponent("mimi_\(f.string(from: Date()))_\(tag).db")

        try lock.withLock {
            var dstDb: OpaquePointer?
            if sqlite3_open(dst.path, &dstDb) != SQLITE_OK {
                if let dstDb { sqlite3_close(dstDb) }
                throw MimiDBError.backupFailed("无法创建备份文件")
            }
            defer { sqlite3_close(dstDb) }

            guard let bHandle = sqlite3_backup_init(dstDb, "main", db, "main") else {
                throw MimiDBError.backupFailed("sqlite3_backup_init 失败")
            }
            sqlite3_backup_step(bHandle, -1)
            sqlite3_backup_finish(bHandle)
        }

        let files = try listBackups()
        if files.count > keep {
            for old in files.dropFirst(keep) {
                try? FileManager.default.removeItem(at: old)
            }
        }
        return dst
    }

    public func listBackups() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: backupDirectory.path) else { return [] }
        let items = try FileManager.default.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: [.creationDateKey])
        return items.filter { $0.lastPathComponent.hasPrefix("mimi_") && $0.pathExtension == "db" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
