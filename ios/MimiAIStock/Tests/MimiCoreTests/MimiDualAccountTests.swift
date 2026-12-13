import XCTest
@testable import MimiCore

final class MimiDualAccountTests: XCTestCase {

    func testLiveHoldingAddEditDeleteRestoreWithoutFakeSell() throws {
        let db = try MimiDatabase(path: ":memory:")
        let svc = PositionAdvisorService(db: db)

        let addRes = svc.addHolding(
            code: "600519", name: "贵州茅台", buyPrice: 1500.0, qty: 100,
            buyDate: "2026-04-01", buyTime: "10:15:00", fees: 15.0, notes: "实盘测试"
        )
        XCTAssertTrue(addRes.ok)

        var holdings = svc.listHoldings()
        XCTAssertEqual(holdings.count, 1)
        let hid = holdings[0].id
        XCTAssertEqual(holdings[0].accountType, "live")
        XCTAssertEqual(holdings[0].buyTime, "10:15:00")
        XCTAssertEqual(holdings[0].fees, 15.0, accuracy: 0.001)

        // Edit holding
        let editRes = svc.updateHolding(
            id: hid, name: "贵州茅台", buyPrice: 1510.0, qty: 200,
            buyDate: "2026-03-30", buyTime: "14:20:00", fees: 25.0,
            stopLoss: 1420.0, takeProfit1: 1620.0, takeProfit2: 1700.0, notes: "更新后"
        )
        XCTAssertTrue(editRes.ok)
        holdings = svc.listHoldings()
        XCTAssertEqual(holdings[0].qty, 200)
        XCTAssertEqual(holdings[0].buyDate, "2026-03-30")
        XCTAssertEqual(holdings[0].buyTime, "14:20:00")

        // Soft delete: must NOT create fake sell record & must preserve add action
        let actionsBefore = svc.listActions(holdingId: hid)
        XCTAssertEqual(actionsBefore.count, 1)

        let delRes = svc.deleteHolding(id: hid)
        XCTAssertTrue(delRes.ok)
        XCTAssertEqual(svc.listHoldings().count, 0)
        XCTAssertEqual(svc.listDeletedHoldings().count, 1)

        let actionsAfterDelete = svc.listActions(holdingId: hid)
        XCTAssertEqual(actionsAfterDelete.count, 1) // no fake sell

        // Restore holding
        let restRes = svc.restoreHolding(id: hid)
        XCTAssertTrue(restRes.ok)
        XCTAssertEqual(svc.listHoldings().count, 1)
        XCTAssertEqual(svc.listDeletedHoldings().count, 0)
    }

    func testHistoricalAndTodayTPlusOneAndBatchFIFO() throws {
        let db = try MimiDatabase(path: ":memory:")
        let svc = PositionAdvisorService(db: db)

        // Historical holding bought 2026-04-01 -> sellable on 2026-04-02
        _ = svc.addHolding(
            code: "000001", name: "平安银行", buyPrice: 10.0, qty: 200,
            buyDate: "2026-04-01", buyTime: "10:00:00", fees: 5.0
        )
        // Same stock batch buy today 2026-04-02 -> weighted cost & today batch T+1 locked
        _ = svc.addHolding(
            code: "000001", name: "平安银行", buyPrice: 11.0, qty: 100,
            buyDate: "2026-04-02", buyTime: "13:30:00", fees: 5.0
        )

        let holdings = svc.listHoldings()
        XCTAssertEqual(holdings.count, 1)
        let h = holdings[0]
        XCTAssertEqual(h.qty, 300)
        XCTAssertEqual(h.costPrice, (2000.0 + 1100.0 + 10.0) / 300.0, accuracy: 0.001)

        // On 2026-04-02, only the 200 shares from 2026-04-01 are sellable
        let sellable = svc.calcLiveSellableQty(holding: h, currentDate: "2026-04-02")
        XCTAssertEqual(sellable, 200)

        // Attempting to sell 250 shares on 2026-04-02 must fail T+1 check
        let overSell = svc.recordAction(holdingId: h.id, actionType: "sell", price: 11.5, qty: 250, tradeDate: "2026-04-02")
        XCTAssertFalse(overSell.ok)

        // Selling 100 shares succeeds, leaving 100 sellable from 2026-04-01
        let validSell = svc.recordAction(holdingId: h.id, actionType: "sell", price: 11.5, qty: 100, tradeDate: "2026-04-02")
        XCTAssertTrue(validSell.ok)
        let updated = svc.listHoldings()[0]
        XCTAssertEqual(updated.qty, 200)
        XCTAssertEqual(svc.calcLiveSellableQty(holding: updated, currentDate: "2026-04-02"), 100)

        // Today-only holding is completely T+1 locked
        _ = svc.addHolding(code: "300750", name: "宁德时代", buyPrice: 200.0, qty: 100, buyDate: "2026-04-02")
        let todayOnly = svc.listHoldings().first(where: { $0.code == "300750" })!
        XCTAssertEqual(svc.calcLiveSellableQty(holding: todayOnly, currentDate: "2026-04-02"), 0)
    }

    func testPaperTradingRetainsTPlusOneAndIsolationFromLive() throws {
        let db = try MimiDatabase(path: ":memory:")
        let paper = PaperTradingEngine(db: db)
        let advisor = PositionAdvisorService(db: db)
        let center = HoldingCenterService(db: db)

        // Buy in paper account on 2026-04-02
        let pBuy = paper.submitBuy(
            code: "000001", name: "平安银行", price: 10.0, prevClose: 9.9,
            volume: 1_000_000, stopLoss: 9.4, takeProfit: 10.8, tradeDate: "2026-04-02"
        )
        XCTAssertTrue(pBuy.ok)
        // Same-day paper sell blocked by T+1
        let pSellSameDay = paper.submitSell(
            code: "000001", price: 10.5, prevClose: 10.0, volume: 1_000_000, tradeDate: "2026-04-02"
        )
        XCTAssertFalse(pSellSameDay.ok)

        // Add large live holding: must NOT affect paper account overview
        _ = advisor.addHolding(code: "600519", name: "贵州茅台", buyPrice: 1500.0, qty: 100, buyDate: "2026-04-01")
        let paperSummary = paper.summary()
        XCTAssertEqual(paperSummary.initialCapital, 10000.0, accuracy: 0.01)

        // Unconfigured live capital must NOT fabricate totalAssets / availableCash
        let liveItem = center.evaluateUnifiedPosition(
            holdingId: 1, sourceKind: "live", code: "600519", name: "贵州茅台",
            qty: 100, availQty: 100, frozenQty: 0, costPrice: 1500.0,
            stopLoss: 1425.0, takeProfit1: 1620.0, takeProfit2: 1700.0,
            buyDate: "2026-04-01", buyReason: "实盘", quote: nil, bars: [], sectorRank: nil,
            currentDate: "2026-04-02", dataSource: "测试", updatedAt: "10:00", dataStatus: "实时"
        )
        let liveUnsetOverview = center.buildOverview(
            accountType: "live", paperSummary: nil,
            liveInitialCapital: nil, liveAvailableCash: nil, liveRealizedPnl: 0.0,
            items: [liveItem], dataSource: "测试", updatedAt: "10:00", dataStatus: "实时"
        )
        XCTAssertFalse(liveUnsetOverview.hasCapitalConfigured)
        XCTAssertEqual(liveUnsetOverview.availableCash, 0.0, accuracy: 0.01)

        // Configured live capital is isolated from paper
        advisor.saveLiveCapitalConfig(initialCapital: 200000.0, availableCash: 50000.0)
        let cfg = advisor.getLiveCapitalConfig()
        XCTAssertEqual(cfg.initialCapital ?? 0, 200000.0, accuracy: 0.01)
        XCTAssertEqual(cfg.availableCash ?? 0, 50000.0, accuracy: 0.01)

        let liveCfgOverview = center.buildOverview(
            accountType: "live", paperSummary: nil,
            liveInitialCapital: cfg.initialCapital, liveAvailableCash: cfg.availableCash, liveRealizedPnl: 0.0,
            items: [liveItem], dataSource: "测试", updatedAt: "10:00", dataStatus: "实时"
        )
        XCTAssertTrue(liveCfgOverview.hasCapitalConfigured)
        XCTAssertEqual(liveCfgOverview.availableCash, 50000.0, accuracy: 0.01)
    }

    func testDiagnosisHistoryIsolationAndDualAccountMigration() throws {
        let db = try MimiDatabase(path: ":memory:")
        let center = HoldingCenterService(db: db)

        center.saveDiagnosisRecord(HoldingDiagnosisRecord(
            id: 0, holdingId: 1, code: "600519", name: "贵州茅台",
            tag: .hold, healthScore: 82, reason: "实盘诊断", riskFactors: "无",
            refPrice: 1500, modelName: "规则引擎", analyzedAt: "2026-04-02 10:00:00",
            accountType: "live"
        ))
        center.saveDiagnosisRecord(HoldingDiagnosisRecord(
            id: 0, holdingId: 2, code: "000001", name: "平安银行",
            tag: .cautiousHold, healthScore: 68, reason: "模拟诊断", riskFactors: "波动",
            refPrice: 10.5, modelName: "规则引擎", analyzedAt: "2026-04-02 10:05:00",
            accountType: "paper"
        ))

        let liveList = center.listDiagnosisHistory(accountType: "live")
        let paperList = center.listDiagnosisHistory(accountType: "paper")
        XCTAssertEqual(liveList.count, 1)
        XCTAssertEqual(liveList[0].code, "600519")
        XCTAssertEqual(paperList.count, 1)
        XCTAssertEqual(paperList[0].code, "000001")

        // Verify paper tables have account_type = 'paper'
        let paper = PaperTradingEngine(db: db)
        try paper.ensureAccount()
        let acctRows = try db.query("SELECT account_type FROM account LIMIT 1")
        XCTAssertEqual(acctRows.first?["account_type"] as? String, "paper")
    }
}
