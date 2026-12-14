import XCTest
@testable import MimiCore

final class MimiBatchATests: XCTestCase {

    func testSchemaHasExact27TablesAnd6Indexes() throws {
        let db = try MimiDatabase(path: ":memory:")
        let tables = try db.listTables()
        let indexes = try db.listIndexes()

        XCTAssertEqual(tables.count, 47, "必须严格创建 47 张表（含27张基础表+7张升级表+6张V2投研表+3张V2交易账本表+4张V3统一升级表）")
        XCTAssertEqual(Set(tables), Set(MimiSchema.expectedTables), "表名必须与电脑版完全一致")
        XCTAssertEqual(Set(indexes), Set(MimiSchema.expectedIndexes), "索引名必须与电脑版完全一致")
    }

    func testTransactionRollbackAndBackup() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mimi_batch_a_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dbPath = tmpDir.appendingPathComponent("mimi.db").path
        let backupDir = tmpDir.appendingPathComponent("backups")
        let db = try MimiDatabase(path: dbPath, backupDir: backupDir)

        try db.setKV("test_key", value: "ok")
        XCTAssertEqual(try db.getKV("test_key"), "ok")

        // 事务回滚测试
        struct DummyErr: Error {}
        XCTAssertThrowsError(try db.transaction { exec in
            try exec("INSERT INTO stock_list(code,name,updated_at) VALUES(?,?,?)",
                     [.text("000001"), .text("平安银行"), .text("2026-12-13")])
            throw DummyErr()
        })
        let rows = try db.query("SELECT * FROM stock_list WHERE code='000001'")
        XCTAssertTrue(rows.isEmpty, "事务回滚后不应写入记录")

        // 备份测试
        let bURL = try db.backup(tag: "test")
        XCTAssertNotNil(bURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bURL!.path))
        let backups = try db.listBackups()
        XCTAssertEqual(backups.count, 1)
    }

    func testParsersAndCircuitBreaker() throws {
        // 1. Eastmoney Index Spot
        let emIdxJSON = """
        {"data":{"diff":[{"f2":3629.1,"f3":-0.65,"f4":-23.61,"f6":8.51e11,"f12":"000001","f14":"上证指数","f18":3652.71}]}}
        """.data(using: .utf8)!
        let emIdx = try MarketDataProvider.parseEastmoneyIndexSpot(data: emIdxJSON)
        XCTAssertEqual(emIdx.count, 1)
        XCTAssertEqual(emIdx[0].code, "000001")
        XCTAssertEqual(emIdx[0].pctChg, -0.65, accuracy: 1e-6)

        // 2. Sina Index Spot
        let sinaText = #"var hq_str_s_sh000001="上证指数,3629.0979,-23.6099,-0.65,5584035,85187848";"#
        let sinaIdx = MarketDataProvider.parseSinaIndexSpot(text: sinaText)
        XCTAssertEqual(sinaIdx.count, 1)
        XCTAssertEqual(sinaIdx[0].price, 3629.0979, accuracy: 1e-4)

        // 3. Tencent Daily Hist (volume 手 -> 股)
        let txJSON = """
        {"data":{"sz000001":{"qfqday":[["2026-12-10","12.00","12.05","12.10","11.95","100000"],["2026-12-11","12.10","12.15","12.20","12.00","150000"]]}}}
        """.data(using: .utf8)!
        let txBars = try MarketDataProvider.parseTencentDailyHist(data: txJSON, symbol: "sz000001")
        XCTAssertEqual(txBars.count, 2)
        XCTAssertEqual(txBars[1].volume, 15_000_000.0, accuracy: 1e-3)
        XCTAssertNotNil(txBars[1].pctChg)

        // 4. Circuit Breaker 600s
        let db = try MimiDatabase(path: ":memory:")
        let provider = MarketDataProvider(db: db)
        XCTAssertFalse(provider.isBlocked(sourceKey: "em_push2"))
        provider.markBlocked(sourceKey: "em_push2", seconds: 600)
        XCTAssertTrue(provider.isBlocked(sourceKey: "em_push2"))
        let tel = provider.getTelemetry()
        XCTAssertNotNil(tel.blockedSources["em_push2"])
    }
}
