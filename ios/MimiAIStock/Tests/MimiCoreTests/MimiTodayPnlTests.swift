import XCTest
@testable import MimiCore

final class MimiTodayPnlTests: XCTestCase {

    func testCarriedPositionUpDownAndExDividend() throws {
        let db = try MimiDatabase(path: ":memory:")
        let svc = TradeLedgerService(db: db)
        try svc.updateInitialCapital(accountType: .paper, newCapital: 50000.0)

        // 昨日持有 1000 股（2026-12-13 买入）
        _ = try svc.addTrade(
            accountType: .paper, code: "600519", name: "贵州茅台", side: .buy,
            tradeDate: "2026-12-13", price: 10.0, qty: 1000, asOfDate: "2026-12-14"
        )

        // 1. 昨日持有1000股，今日上涨1元 (prevClose 10.0 -> price 11.0) => +1000.00
        let up = svc.replayAccount(
            accountType: .paper,
            quoteInputs: ["600519": LedgerQuoteInput(price: 11.0, prevClose: 10.0, pctChg: 10.0)],
            asOfDate: "2026-12-14"
        )
        XCTAssertTrue(up.dashboard.todayPnlDetail?.isDataValid ?? false)
        XCTAssertEqual(up.dashboard.todayPnl, 1000.0, accuracy: 0.01)

        // 2. 昨日持有1000股，今日下跌1元 (prevClose 10.0 -> price 9.0) => -1000.00
        let down = svc.replayAccount(
            accountType: .paper,
            quoteInputs: ["600519": LedgerQuoteInput(price: 9.0, prevClose: 10.0, pctChg: -10.0)],
            asOfDate: "2026-12-14"
        )
        XCTAssertEqual(down.dashboard.todayPnl, -1000.0, accuracy: 0.01)

        // 18. 除权除息：昨日收盘10.0，10派5元后除息参考价 9.50，今日现价 9.80 => +300.00
        let exDiv = svc.replayAccount(
            accountType: .paper,
            quoteInputs: ["600519": LedgerQuoteInput(price: 9.8, prevClose: 10.0, exDividendPrevClose: 9.5, pctChg: 3.16)],
            asOfDate: "2026-12-14"
        )
        XCTAssertEqual(exDiv.dashboard.todayPnl, 300.0, accuracy: 0.01)
    }

    func testTodayBuyUpDownAndPartialFullSellAndMultiTrades() throws {
        let db = try MimiDatabase(path: ":memory:")
        let svc = TradeLedgerService(db: db)
        try svc.updateInitialCapital(accountType: .paper, newCapital: 100000.0)

        // 3 & 4. 今日买入 1000 股 @ 10.50（手续费 5.00），不按前收 10.00 误算全天涨幅
        let bToday = try svc.addTrade(
            accountType: .paper, code: "000001", name: "平安银行", side: .buy,
            tradeDate: "2026-12-14", price: 10.5, qty: 1000, customFees: 5.0, asOfDate: "2026-12-14"
        )
        // 现价 11.00 => 1000 * (11.0 - 10.5) - 5.0 = +495.00
        let buyUp = svc.replayAccount(
            accountType: .paper,
            quoteInputs: ["000001": LedgerQuoteInput(price: 11.0, prevClose: 10.0, pctChg: 10.0)],
            asOfDate: "2026-12-14"
        )
        XCTAssertEqual(buyUp.dashboard.todayPnl, 495.0, accuracy: 0.01)

        // 现价 10.00 => 1000 * (10.0 - 10.5) - 5.0 = -505.00
        let buyDown = svc.replayAccount(
            accountType: .paper,
            quoteInputs: ["000001": LedgerQuoteInput(price: 10.0, prevClose: 10.0, pctChg: 0.0)],
            asOfDate: "2026-12-14"
        )
        XCTAssertEqual(buyDown.dashboard.todayPnl, -505.0, accuracy: 0.01)

        // 5 & 6 & 7. 昨日持仓 1000 股 (ref 10.0) + 今日部分卖出 400 @ 11.0 (fee 8.0) + 今日再买 200 @ 10.2 (fee 5.0)
        _ = try svc.softDeleteTrade(id: bToday.recordId, accountType: .paper, asOfDate: "2026-12-14")
        _ = try svc.addTrade(
            accountType: .paper, code: "600036", name: "招商银行", side: .buy,
            tradeDate: "2026-12-13", price: 9.8, qty: 1000, customFees: 5.0, asOfDate: "2026-12-14"
        )
        let sPart = try svc.addTrade(
            accountType: .paper, code: "600036", name: "招商银行", side: .sell,
            tradeDate: "2026-12-14", tradeTime: "10:00:00", price: 11.0, qty: 400, customFees: 8.0, asOfDate: "2026-12-14"
        )
        let q600036 = ["600036": LedgerQuoteInput(price: 10.8, prevClose: 10.0, pctChg: 8.0)]
        // 剩余600股浮盈 = 600*(10.8-10.0) = 480; 卖出400股实现 = 400*(11.0-10.0) = 400; 费用 = 8 => 872.00
        let partRes = svc.replayAccount(accountType: .paper, quoteInputs: q600036, asOfDate: "2026-12-14")
        XCTAssertEqual(partRes.dashboard.todayPnl, 872.0, accuracy: 0.01)

        // 再买 200 股 @ 10.20 (fee 5.0) => 终持 800 股*10.8 - 1000*10.0 + 4400 - 2040 - 13 = 8640 - 10000 + 2360 - 13 = +987.00
        _ = try svc.addTrade(
            accountType: .paper, code: "600036", name: "招商银行", side: .buy,
            tradeDate: "2026-12-14", tradeTime: "11:00:00", price: 10.2, qty: 200, customFees: 5.0, asOfDate: "2026-12-14"
        )
        let multiRes = svc.replayAccount(accountType: .paper, quoteInputs: q600036, asOfDate: "2026-12-14")
        XCTAssertEqual(multiRes.dashboard.todayPnl, 987.0, accuracy: 0.01)

        // 12 & 13. 删除卖出记录后重新计算 & 恢复卖出记录后重新计算
        _ = try svc.softDeleteTrade(id: sPart.recordId, accountType: .paper, asOfDate: "2026-12-14")
        let afterDelSell = svc.replayAccount(accountType: .paper, quoteInputs: q600036, asOfDate: "2026-12-14")
        // 1000*0.8 + 200*(10.8-10.2) - 5 = 800 + 120 - 5 = 915.00
        XCTAssertEqual(afterDelSell.dashboard.todayPnl, 915.0, accuracy: 0.01)

        _ = try svc.restoreTrade(id: sPart.recordId, accountType: .paper, asOfDate: "2026-12-14")
        let afterRestoreSell = svc.replayAccount(accountType: .paper, quoteInputs: q600036, asOfDate: "2026-12-14")
        XCTAssertEqual(afterRestoreSell.dashboard.todayPnl, 987.0, accuracy: 0.01)
    }

    func testOpeningCapitalChangeIsolationDataValidityAndRestart() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("mimi_tpnl_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbPath = tmpDir.appendingPathComponent("tpnl.db").path

        let validQuotes = ["600519": LedgerQuoteInput(price: 11.0, prevClose: 10.0, pctChg: 10.0, updatedAt: "2026-12-14 14:55:00")]

        do {
            let db = try MimiDatabase(path: dbPath)
            let svc = TradeLedgerService(db: db)
            let hc = HoldingCenterService(db: db)

            // 8 & 9. 历史补录 + 期初持仓（不误算为今日成交）
            _ = try svc.addOpeningPosition(
                accountType: .paper, code: "600519", name: "贵州茅台",
                qty: 500, costPrice: 9.0, entryDate: "2026-12-01"
            )
            _ = try svc.addTrade(
                accountType: .paper, code: "600519", name: "贵州茅台", side: .buy,
                tradeDate: "2026-12-10", price: 9.5, qty: 500, asOfDate: "2026-12-14"
            )
            // 14. 实盘独立买入（不影响模拟账户今日盈亏）
            _ = try svc.addTrade(
                accountType: .live, code: "600519", name: "贵州茅台", side: .buy,
                tradeDate: "2026-12-10", price: 9.0, qty: 200, asOfDate: "2026-12-14"
            )

            // 11. 当日存入/修改初始资金，绝不把入金算作今日盈利
            let beforeCap = svc.replayAccount(accountType: .paper, quoteInputs: validQuotes, asOfDate: "2026-12-14")
            try svc.updateInitialCapital(accountType: .paper, newCapital: 80000.0)
            let afterCap = svc.replayAccount(accountType: .paper, quoteInputs: validQuotes, asOfDate: "2026-12-14")
            XCTAssertEqual(beforeCap.dashboard.todayPnl, 1000.0, accuracy: 0.01)
            XCTAssertEqual(afterCap.dashboard.todayPnl, 1000.0, accuracy: 0.01)

            // 实盘单独计算今日盈亏：200 * (11 - 10) = +200.00
            let liveOutcome = svc.replayAccount(accountType: .live, quoteInputs: validQuotes, asOfDate: "2026-12-14")
            XCTAssertEqual(liveOutcome.dashboard.todayPnl, 200.0, accuracy: 0.01)

            // 15. 跨页面今日盈亏一致（HoldingAccountOverview.todayPnl == LedgerAccountDashboard.todayPnl）
            let summary = PaperAccountSummary(
                initialCapital: afterCap.dashboard.initialCapital, cash: afterCap.dashboard.availableCash,
                frozen: 0, marketValue: afterCap.dashboard.marketValue, total: afterCap.dashboard.totalAssets,
                floatingPnl: afterCap.dashboard.unrealizedPnl, realizedPnl: afterCap.dashboard.realizedPnl,
                cumReturnPct: afterCap.dashboard.totalReturnPct, drawdownPct: 0, maxDrawdownPct: 0,
                positionCount: 1, tradeCount: 1, winRatePct: 0, profitFactor: 0
            )
            let overview = hc.buildOverview(
                accountType: "paper", paperSummary: summary,
                todayPnlOverride: afterCap.dashboard.todayPnl,
                items: [], dataSource: "账本", updatedAt: "2026-12-14", dataStatus: "实时"
            )
            XCTAssertEqual(overview.todayPnl, afterCap.dashboard.todayPnl, accuracy: 0.01)

            // 16. 前收盘价缺失 => isDataValid == false
            let missingPrev = svc.replayAccount(
                accountType: .paper,
                quoteInputs: ["600519": LedgerQuoteInput(price: 11.0, prevClose: 0.0, pctChg: 0.0)],
                asOfDate: "2026-12-14"
            )
            XCTAssertFalse(missingPrev.dashboard.todayPnlDetail?.isDataValid ?? true)
            XCTAssertTrue(missingPrev.dashboard.todayPnlDetail?.statusNote.contains("缺少前收盘价") ?? false)

            // 17. 最新行情过期 => isDataValid == false
            let staleQ = svc.replayAccount(
                accountType: .paper,
                quoteInputs: ["600519": LedgerQuoteInput(price: 11.0, prevClose: 10.0, pctChg: 10.0, isStale: true)],
                asOfDate: "2026-12-14"
            )
            XCTAssertFalse(staleQ.dashboard.todayPnlDetail?.isDataValid ?? true)

            // 19. 停牌情况 => isDataValid == false
            let suspQ = svc.replayAccount(
                accountType: .paper,
                quoteInputs: ["600519": LedgerQuoteInput(price: 10.0, prevClose: 10.0, isSuspended: true)],
                asOfDate: "2026-12-14"
            )
            XCTAssertFalse(suspQ.dashboard.todayPnlDetail?.isDataValid ?? true)
        }

        // 20. App 重启后数据一致性
        let reopened = TradeLedgerService(db: try MimiDatabase(path: dbPath))
        let restarted = reopened.replayAccount(accountType: .paper, quoteInputs: validQuotes, asOfDate: "2026-12-14")
        XCTAssertEqual(restarted.dashboard.todayPnl, 1000.0, accuracy: 0.01)
    }
}
