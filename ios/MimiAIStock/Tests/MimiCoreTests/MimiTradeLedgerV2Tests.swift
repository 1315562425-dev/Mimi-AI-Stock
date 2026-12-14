import XCTest
@testable import MimiCore

final class MimiTradeLedgerV2Tests: XCTestCase {

    func testPaperAndLiveAccountIsolationAndInitialCapital() throws {
        let db = try MimiDatabase(path: ":memory:")
        let svc = TradeLedgerService(db: db)

        // 模拟账户买入
        let resP = try svc.addTrade(
            accountType: .paper, code: "600519", name: "贵州茅台", side: .buy,
            tradeDate: "2026-12-10", price: 10.0, qty: 200, reason: "放量突破"
        )
        XCTAssertEqual(resP.outcome.positions.count, 1)
        XCTAssertEqual(resP.outcome.positions[0].qty, 200)

        // 实盘账户买入（互不影响）
        let resL = try svc.addTrade(
            accountType: .live, code: "000001", name: "平安银行", side: .buy,
            tradeDate: "2026-12-10", price: 12.0, qty: 500, reason: "实盘录入"
        )
        XCTAssertEqual(resL.outcome.positions.count, 1)
        XCTAssertEqual(resL.outcome.positions[0].code, "000001")

        // 验证两账户彻底隔离
        let paperAgain = svc.replayAccount(accountType: .paper, asOfDate: "2026-12-14")
        let liveAgain = svc.replayAccount(accountType: .live, asOfDate: "2026-12-14")
        XCTAssertEqual(paperAgain.positions.map { $0.code }, ["600519"])
        XCTAssertEqual(liveAgain.positions.map { $0.code }, ["000001"])
        XCTAssertEqual(paperAgain.dashboard.initialCapital, 10000.0, accuracy: 0.01)
        XCTAssertEqual(liveAgain.dashboard.initialCapital, 100000.0, accuracy: 0.01)

        // 修改初始资金不篡改历史成交
        try svc.updateInitialCapital(accountType: .paper, newCapital: 20000.0)
        let paperCapMod = svc.replayAccount(accountType: .paper, asOfDate: "2026-12-14")
        XCTAssertEqual(paperCapMod.dashboard.initialCapital, 20000.0, accuracy: 0.01)
        XCTAssertEqual(paperCapMod.records.count, 1)
    }

    func testBatchBuyPartialSellFullSellAndTPlusOneRule() throws {
        let db = try MimiDatabase(path: ":memory:")
        let svc = TradeLedgerService(db: db)

        // 历史日期分批买入
        let b1 = try svc.addTrade(
            accountType: .paper, code: "600036", name: "招商银行", side: .buy,
            tradeDate: "2026-12-10", tradeTime: "09:35:00", price: 30.0, qty: 100, asOfDate: "2026-12-14"
        )
        let b2 = try svc.addTrade(
            accountType: .paper, code: "600036", name: "招商银行", side: .buy,
            tradeDate: "2026-12-11", tradeTime: "10:00:00", price: 32.0, qty: 100, asOfDate: "2026-12-14"
        )
        XCTAssertEqual(b2.outcome.positions[0].qty, 200)

        // 当天买入当天卖出必须被 T+1 拦截
        XCTAssertThrowsError(try svc.addTrade(
            accountType: .paper, code: "600036", name: "招商银行", side: .sell,
            tradeDate: "2026-12-10", tradeTime: "14:00:00", price: 31.0, qty: 100, asOfDate: "2026-12-14"
        )) { err in
            guard case TradeLedgerError.tPlusOneViolation = err else {
                XCTFail("应触发 T+1 规则拦截，实际错误：\(err)")
                return
            }
        }

        // 2026-12-11 当天买入的 100 股不可卖，但 12-10 买入的 100 股可卖
        let t1Mid = svc.replayAccount(accountType: .paper, asOfDate: "2026-12-11")
        XCTAssertEqual(t1Mid.positions[0].qty, 200)
        XCTAssertEqual(t1Mid.positions[0].availQty, 100)

        // 部分卖出 100 股（2026-12-12）
        let s1 = try svc.addTrade(
            accountType: .paper, code: "600036", name: "招商银行", side: .sell,
            tradeDate: "2026-12-12", price: 35.0, qty: 100, reason: "止盈", asOfDate: "2026-12-14"
        )
        XCTAssertEqual(s1.outcome.positions.count, 1)
        XCTAssertEqual(s1.outcome.positions[0].qty, 100)
        XCTAssertGreaterThan(s1.outcome.dashboard.realizedPnl, 0)

        // 全部卖出剩余 100 股（2026-12-13）
        let s2 = try svc.addTrade(
            accountType: .paper, code: "600036", name: "招商银行", side: .sell,
            tradeDate: "2026-12-13", price: 36.0, qty: 100, reason: "全部止盈", asOfDate: "2026-12-14"
        )
        XCTAssertTrue(s2.outcome.positions.isEmpty)
        XCTAssertEqual(s2.outcome.dashboard.sellCount, 2)
        XCTAssertEqual(s2.outcome.dashboard.winRatePct, 100.0, accuracy: 0.01)
        _ = b1
    }

    func testSoftDeleteRecalculationUndoEditAndPersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mimi_ledger_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbPath = tmpDir.appendingPathComponent("ledger.db").path

        var buy1Id: Int64 = 0
        var buy2Id: Int64 = 0
        var sellId: Int64 = 0

        do {
            let db = try MimiDatabase(path: dbPath)
            let svc = TradeLedgerService(db: db)

            buy1Id = try svc.addTrade(
                accountType: .live, code: "600519", name: "贵州茅台", side: .buy,
                tradeDate: "2026-12-08", price: 20.0, qty: 200, asOfDate: "2026-12-14"
            ).recordId
            buy2Id = try svc.addTrade(
                accountType: .live, code: "600519", name: "贵州茅台", side: .buy,
                tradeDate: "2026-12-09", price: 22.0, qty: 100, asOfDate: "2026-12-14"
            ).recordId
            sellId = try svc.addTrade(
                accountType: .live, code: "600519", name: "贵州茅台", side: .sell,
                tradeDate: "2026-12-10", price: 25.0, qty: 100, asOfDate: "2026-12-14"
            ).recordId

            // 1. 若删除 buy1Id (200股)，后续 12-10 卖出时仅有 100 股可卖 -> 仍合法但会重算成本与现金
            // 但若再试图删掉导致持仓不足则拦截：先验证删除卖出记录后的盈亏与现金重算
            let afterDelSell = try svc.softDeleteTrade(id: sellId, accountType: .live, asOfDate: "2026-12-14")
            XCTAssertEqual(afterDelSell.positions[0].qty, 300)
            XCTAssertEqual(afterDelSell.dashboard.realizedPnl, 0.0, accuracy: 0.01)
            XCTAssertEqual(afterDelSell.dashboard.sellCount, 0)

            // 2. 撤销恢复卖出记录
            let afterRestoreSell = try svc.restoreTrade(id: sellId, accountType: .live, asOfDate: "2026-12-14")
            XCTAssertEqual(afterRestoreSell.positions[0].qty, 200)
            XCTAssertEqual(afterRestoreSell.dashboard.sellCount, 1)
            XCTAssertGreaterThan(afterRestoreSell.dashboard.realizedPnl, 0)

            // 3. 编辑历史买入记录价格并重算
            let recToEdit = afterRestoreSell.records.first { $0.id == buy2Id }!
            let edited = TradeLedgerRecord(
                id: recToEdit.id, accountType: recToEdit.accountType, code: recToEdit.code, name: recToEdit.name,
                side: recToEdit.side, tradeDate: recToEdit.tradeDate, tradeTime: recToEdit.tradeTime,
                price: 21.0, qty: recToEdit.qty, amount: 2100.0,
                commission: recToEdit.commission, stampTax: recToEdit.stampTax,
                otherFees: recToEdit.otherFees, totalFees: recToEdit.totalFees,
                realizedPnl: 0, realizedPnlPct: 0, reason: "修正价格", notes: "",
                linkedSignalId: "", linkedSafeBuyId: "", stopLoss: 0, takeProfit: 0,
                reviewAIOpinion: "", reviewActualTrend: "", reviewFollowedPlan: true,
                reviewViolatedSL: false, reviewMatchedStrategy: true, reviewNotes: "",
                isDeleted: false, deletedAt: "", createdAt: recToEdit.createdAt, updatedAt: recToEdit.updatedAt
            )
            let afterEdit = try svc.updateTrade(edited, asOfDate: "2026-12-14")
            XCTAssertEqual(afterEdit.positions[0].qty, 200)

            // 4. 删除 buy2Id（100股），持仓从 200 降为 100，现金与盈亏同步重算
            let afterDelBuy2 = try svc.softDeleteTrade(id: buy2Id, accountType: .live, asOfDate: "2026-12-14")
            XCTAssertEqual(afterDelBuy2.positions[0].qty, 100)

            // 5. 若继续尝试删除 buy1Id (200股)，会导致 12-10 卖出 100 股无持仓 -> 必须拦截报错
            XCTAssertThrowsError(try svc.softDeleteTrade(id: buy1Id, accountType: .live, asOfDate: "2026-12-14"))
        }

        // 6. 模拟 App 重启：重新打开 SQLite 文件，确认 buy2Id 仍保持软删除状态
        let reopenedDb = try MimiDatabase(path: dbPath)
        let reopenedSvc = TradeLedgerService(db: reopenedDb)
        let restarted = reopenedSvc.replayAccount(accountType: .live, asOfDate: "2026-12-14")
        XCTAssertEqual(restarted.positions[0].qty, 100)
        XCTAssertFalse(restarted.records.contains { $0.id == buy2Id })
        XCTAssertTrue(restarted.deletedRecords.contains { $0.id == buy2Id })
    }

    func testLegacyDatabaseMigrationPreservesOldRecords() throws {
        let db = try MimiDatabase(path: ":memory:")
        // 写入旧版 user_trade_actions 记录
        try db.execute(
            """
            INSERT INTO user_trade_actions(holding_id, ts, trade_date, code, name, action_type, price, qty, fees, reason, account_type, trade_time)
            VALUES(1, '2026-12-01 10:00:00', '2026-12-01', '600519', '贵州茅台', 'buy', 150.0, 100, 5.0, '旧库记录', 'live', '10:00:00')
            """,
            params: []
        )
        let svc = TradeLedgerService(db: db)
        let liveOutcome = svc.replayAccount(accountType: .live, asOfDate: "2026-12-14")
        XCTAssertEqual(liveOutcome.records.count, 1)
        XCTAssertEqual(liveOutcome.records[0].code, "600519")
        XCTAssertEqual(liveOutcome.positions.count, 1)
        XCTAssertEqual(liveOutcome.positions[0].qty, 100)
    }
}
