import Foundation
import SQLite3

struct Stage0TestRecord: Identifiable {
    let id: Int64
    let label: String
    let createdAt: String
}

final class Stage0SQLiteStore: ObservableObject {
    @Published private(set) var records: [Stage0TestRecord] = []
    @Published private(set) var dbPath: String = ""
    @Published private(set) var lastStatus: String = "未初始化"

    private var db: OpaquePointer?
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init() {
        openDatabase()
        createTable()
        loadRecords()
        if records.isEmpty {
            insertTestRecord(label: "Stage0 首次启动自动写入")
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private func openDatabase() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let fileURL = docs.appendingPathComponent("mimi_stage0_test.db")
        dbPath = fileURL.path

        if sqlite3_open(fileURL.path, &db) == SQLITE_OK {
            lastStatus = "SQLite 已连接"
        } else {
            let err = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "未知错误"
            lastStatus = "SQLite 打开失败: \(err)"
        }
    }

    private func createTable() {
        guard let db else { return }
        let sql = """
        CREATE TABLE IF NOT EXISTS stage0_test (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            label TEXT NOT NULL,
            created_at TEXT NOT NULL
        );
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let err = errMsg.map { String(cString: $0) } ?? "建表失败"
            sqlite3_free(errMsg)
            lastStatus = "SQLite 建表失败: \(err)"
        }
    }

    func insertTestRecord(label: String? = nil) {
        guard let db else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let now = formatter.string(from: Date())
        let text = label ?? "手动写入测试 #\(records.count + 1)"

        let sql = "INSERT INTO stage0_test (label, created_at) VALUES (?, ?);"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, (text as NSString).utf8String, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, (now as NSString).utf8String, -1, SQLITE_TRANSIENT)
            if sqlite3_step(stmt) == SQLITE_DONE {
                lastStatus = "写入成功 (\(now))"
            } else {
                lastStatus = "写入失败"
            }
        }
        sqlite3_finalize(stmt)
        loadRecords()
    }

    func loadRecords() {
        guard let db else { return }
        let sql = "SELECT id, label, created_at FROM stage0_test ORDER BY id DESC LIMIT 20;"
        var stmt: OpaquePointer?
        var loaded: [Stage0TestRecord] = []

        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = sqlite3_column_int64(stmt, 0)
                let label = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                let createdAt = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                loaded.append(Stage0TestRecord(id: id, label: label, createdAt: createdAt))
            }
        }
        sqlite3_finalize(stmt)
        records = loaded
    }
}
