import XCTest
@testable import MimiCore

final class MimiPaperSyncTests: XCTestCase {

    private func assertThreeViewsConsistent(
        svc: TradeLedgerService,
        holdingCenter: HoldingCenterService,
        quotes: [String: (price: Double, pctChg: Double)] = [:],
        asOfDate: String = "2026-12-14",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let outcome = svc.replayAccount(accountType: .paper, quotes: quotes, asOfDate: asOfDate)
        let dash = outcome.dashboard

        // 模拟「我的持仓 -> 模拟持仓」与「模拟交易 -> 模拟持仓」使用同一份 paperLedgerOutcome.positions
        let items: [UnifiedHoldingItem] = outcome.positions.enumerated().map { idx, p in
            let q = SpotQuote(
                code: p.code, name: p.name, price: p.lastPrice, pctChg: p.todayChangePct, change: 0,
                volume: 0, amount: 0, high: p.lastPrice, low: p.lastPrice, open: p.lastPrice, prevClose: p.lastPrice,
                volumeRatio: nil, turnover: nil, pe: nil, pb: nil, totalMv: nil, floatMv: nil
            )
            return holdingCenter.evaluateUnifiedPosition(
                holdingId: Int64(idx + 1), sourceKind: "paper",
                code: p.code, name: p.name, qty: p.qty, availQty: p.availQty, frozenQty: max(0, p.qty - p.availQty),
                costPrice: p.costPrice, fees: 0, stopLoss: p.stopLoss, takeProfit1: p.takeProfit, takeProfit2: p.takeProfit,
                buyDate: p.buyDate, buyTime: "09:30:00", buyReason: p.buyReason,
                quote: q, bars: [], sectorRank: nil, currentDate: asOfDate,
                dataSource: "账本重算", updatedAt: asOfDate, dataStatus: "已同步"
            )
        }
        let syncedSummary = PaperAccountSummary(
            initialCapital: dash.initialCapital, cash: dash.availableCash, frozen: 0,
            marketValue: dash.marketValue, total: dash.totalAssets,
            floatingPnl: dash.unrealizedPnl, realizedPnl: dash.realizedPnl,
            cumReturnPct: dash.totalReturnPct, drawdownPct: dash.maxDrawdownPct,
            maxDrawdownPct: dash.maxDrawdownPct, positionCount: items.count,
            tradeCount: dash.tradeCount, winRatePct: dash.winRatePct, profitFactor: dash.profitFactor
        )
        let overview = holdingCenter.buildOverview(
            accountType: "paper", paperSummary: syncedSummary, items: items,
            dataSource: "账本重算", updatedAt: asOfDate, dataStatus: "已同步"
        )

        // 验收标准：三处股票数量、代码、持仓数量、成本、市值、浮盈亏、总资产完全一致
        XCTAssertEqual(items.count, outcome.positions.count, file: file, line: line)
        for (item, pos) in zip(items, outcome.positions) {
            XCTAssertEqual(item.code, pos.code, file: file, line: line)
            XCTAssertEqual(item.qty, pos.qty, file: file, line: line)
            XCTAssertEqual(item.costPrice, pos.costPrice, accuracy: 0.01, file: file, line: line)
            XCTAssertEqual(item.currentPrice * Double(item.qty), pos.marketValue, accuracy: 0.02, file: file, line: line)
            XCTAssertEqual(item.floatingPnl, pos.floatingPnl, accuracy: 0.02, file: file, line: line)
        }
        XCTAssertEqual(overview.availableCash, dash.availableCash, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(overview.marketValue, dash.marketValue, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(overview.totalAssets, dash.totalAssets, accuracy: 0.02, file: file, line: line)
        XCTAssertEqual(dash.totalAssets, dash.availableCash + dash.marketValue, accuracy: 0.02, file: file, line: line)
    }

    func testPaperSyncAcrossAllOperationsCodeNormalizationAndRestart() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mimi_sync_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbPath = tmpDir.appendingPathComponent("sync.db").path

        let quotes: [String: (price: Double, pctChg: Double)] = [
            "600519": (12.0, 2.0),
            "000001": (11.0, 1.0)
        ]

        var buyId1: Int64 = 0
        var buyId2: Int64 = 0

        do {
            let db = try MimiDatabase(path: dbPath)
            let svc = TradeLedgerService(db: db)
            let hc = HoldingCenterService(db: db)

            // 1. 模拟买入（含不同代码格式 sh600519 与 600519.SH 不得重复）
            buyId1 = try svc.addTrade(
                accountType: .paper, code: "sh600519", name: "贵州茅台", side: .buy,
                tradeDate: "2026-12-10", price: 10.0, qty: 200, quotes: quotes, asOfDate: "2026-12-14"
            ).recordId
            buyId2 = try svc.addTrade(
                accountType: .paper, code: "600519.SH", name: "贵州茅台", side: .buy,
                tradeDate: "2026-12-11", price: 11.0, qty: 100, quotes: quotes, asOfDate: "2026-12-14"
            ).recordId
            let afterBuys = svc.replayAccount(accountType: .paper, quotes: quotes, asOfDate: "2026-12-14")
            XCTAssertEqual(afterBuys.positions.count, 1) // 同一股票绝不重复
            XCTAssertEqual(afterBuys.positions[0].qty, 300)
            assertThreeViewsConsistent(svc: svc, holdingCenter: hc, quotes: quotes)

            // 2. 实盘成交绝不影响模拟持仓
            _ = try svc.addTrade(
                accountType: .live, code: "000001", name: "平安银行", side: .buy,
                tradeDate: "2026-12-10", price: 10.0, qty: 500, quotes: quotes, asOfDate: "2026-12-14"
            )
            XCTAssertEqual(svc.replayAccount(accountType: .paper, quotes: quotes, asOfDate: "2026-12-14").positions.count, 1)

            // 3. 部分卖出
            let sellRes = try svc.addTrade(
                accountType: .paper, code: "600519", name: "贵州茅台", side: .sell,
                tradeDate: "2026-12-12", price: 12.0, qty: 100, quotes: quotes, asOfDate: "2026-12-14"
            )
            XCTAssertEqual(sellRes.outcome.positions[0].qty, 200)
            assertThreeViewsConsistent(svc: svc, holdingCenter: hc, quotes: quotes)

            // 4. 修改买入记录后三处同步更新成本
            let rec2 = sellRes.outcome.records.first { $0.id == buyId2 }!
            let edited2 = TradeLedgerRecord(
                id: rec2.id, accountType: rec2.accountType, code: rec2.code, name: rec2.name,
                side: rec2.side, tradeDate: rec2.tradeDate, tradeTime: rec2.tradeTime,
                price: 10.5, qty: rec2.qty, amount: 1050.0, commission: rec2.commission,
                stampTax: rec2.stampTax, otherFees: rec2.otherFees, totalFees: rec2.totalFees,
                realizedPnl: 0, realizedPnlPct: 0, reason: "修正", notes: "",
                linkedSignalId: "", linkedSafeBuyId: "", stopLoss: 0, takeProfit: 0,
                reviewAIOpinion: "", reviewActualTrend: "", reviewFollowedPlan: true,
                reviewViolatedSL: false, reviewMatchedStrategy: true, reviewNotes: "",
                isDeleted: false, deletedAt: "", createdAt: rec2.createdAt, updatedAt: rec2.updatedAt
            )
            _ = try svc.updateTrade(edited2, quotes: quotes, asOfDate: "2026-12-14")
            assertThreeViewsConsistent(svc: svc, holdingCenter: hc, quotes: quotes)

            // 5. 删除买入记录进垃圾桶 & 恢复
            _ = try svc.softDeleteTrade(id: buyId2, accountType: .paper, quotes: quotes, asOfDate: "2026-12-14")
            XCTAssertEqual(svc.replayAccount(accountType: .paper, quotes: quotes, asOfDate: "2026-12-14").positions[0].qty, 100)
            assertThreeViewsConsistent(svc: svc, holdingCenter: hc, quotes: quotes)

            _ = try svc.restoreTrade(id: buyId2, accountType: .paper, quotes: quotes, asOfDate: "2026-12-14")
            XCTAssertEqual(svc.replayAccount(accountType: .paper, quotes: quotes, asOfDate: "2026-12-14").positions[0].qty, 200)
            assertThreeViewsConsistent(svc: svc, holdingCenter: hc, quotes: quotes)

            // 6. 修改初始资金后总览同步更新
            try svc.updateInitialCapital(accountType: .paper, newCapital: 25000.0)
            XCTAssertEqual(svc.replayAccount(accountType: .paper, quotes: quotes, asOfDate: "2026-12-14").dashboard.initialCapital, 25000.0, accuracy: 0.01)
            assertThreeViewsConsistent(svc: svc, holdingCenter: hc, quotes: quotes)

            // 7. 全部卖出剩余 200 股后三处同时移除持仓
            _ = try svc.addTrade(
                accountType: .paper, code: "600519", name: "贵州茅台", side: .sell,
                tradeDate: "2026-12-13", price: 12.5, qty: 200, quotes: quotes, asOfDate: "2026-12-14"
            )
            XCTAssertTrue(svc.replayAccount(accountType: .paper, quotes: quotes, asOfDate: "2026-12-14").positions.isEmpty)
            assertThreeViewsConsistent(svc: svc, holdingCenter: hc, quotes: quotes)

            // 历史补录再次买入（用于重启一致性验证）
            _ = try svc.addTrade(
                accountType: .paper, code: "000001", name: "平安银行", side: .buy,
                tradeDate: "2026-12-11", price: 10.0, qty: 300, quotes: quotes, asOfDate: "2026-12-14"
            )
            _ = buyId1
        }

        // 8. App 重启后三处仍然完全一致
        let reopenedDb = try MimiDatabase(path: dbPath)
        let reopenedSvc = TradeLedgerService(db: reopenedDb)
        let reopenedHC = HoldingCenterService(db: reopenedDb)
        assertThreeViewsConsistent(svc: reopenedSvc, holdingCenter: reopenedHC, quotes: quotes)
    }
}
