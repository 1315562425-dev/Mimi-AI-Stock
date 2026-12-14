import XCTest
@testable import MimiCore

final class MimiDataManagementTests: XCTestCase {

    func testCSVExportDBIntegrityAndDuplicateDetection() throws {
        let db = try MimiDatabase(path: ":memory:")
        let svc = TradeLedgerService(db: db)

        _ = try svc.addTrade(
            accountType: .paper, code: "600519", name: "贵州茅台", side: .buy,
            tradeDate: "2026-12-10", tradeTime: "09:35:00", price: 10.0, qty: 200,
            reason: "放量突破", notes: "测试,含逗号", asOfDate: "2026-12-14"
        )

        let csv = DataManagementService.exportTradesCSV(db: db, accountType: .paper)
        XCTAssertTrue(csv.contains("ID,账户,代码,名称"))
        XCTAssertTrue(csv.contains("600519"))
        XCTAssertTrue(csv.contains("\"测试,含逗号\""))

        let health = DataManagementService.checkDatabaseHealth(db: db)
        XCTAssertTrue(health.integrityOk)
        XCTAssertEqual(health.duplicateTradeCount, 0)
        XCTAssertEqual(health.totalTables, 43)

        // 插入一条完全重复的记录，验证重复检测生效
        _ = try svc.addTrade(
            accountType: .paper, code: "600519", name: "贵州茅台", side: .buy,
            tradeDate: "2026-12-10", tradeTime: "09:35:00", price: 10.0, qty: 200,
            reason: "放量突破", notes: "测试,含逗号", asOfDate: "2026-12-14"
        )
        let healthDup = DataManagementService.checkDatabaseHealth(db: db)
        XCTAssertEqual(healthDup.duplicateTradeCount, 1)

        // 插入事件日志并验证读取
        try db.execute("INSERT INTO events(ts, level, message) VALUES('2026-12-14 16:00:00', 'INFO', '系统初始化完成')", params: [])
        let logs = DataManagementService.fetchOperationLogs(db: db)
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs[0].message, "系统初始化完成")
    }
}
