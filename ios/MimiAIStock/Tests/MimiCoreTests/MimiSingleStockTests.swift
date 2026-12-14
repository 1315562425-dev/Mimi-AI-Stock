import XCTest
@testable import MimiCore

final class MimiSingleStockTests: XCTestCase {

    private func makeMockBars(count: Int = 30, basePrice: Double = 20.0, uptrend: Bool = true) -> [DailyBar] {
        var bars: [DailyBar] = []
        var price = basePrice
        for i in 0..<count {
            let delta = uptrend ? 0.15 : -0.10
            price = max(5.0, price + delta)
            let day = String(format: "2026-03-%02d", (i % 28) + 1)
            bars.append(DailyBar(
                date: day, open: price - 0.1, high: price + 0.3,
                low: price - 0.25, close: price,
                volume: 5_000_000 + Double(i) * 100_000,
                amount: (5_000_000 + Double(i) * 100_000) * price,
                turnover: 3.5, pctChg: uptrend ? 1.2 : -0.8
            ))
        }
        return bars
    }

    func testStockCodeRecognitionAndBoardDetection() {
        XCTAssertEqual(SingleStockAnalyzerService.parseStockCode("600519"), "600519")
        XCTAssertEqual(SingleStockAnalyzerService.parseStockCode("sh600519"), "600519")
        XCTAssertEqual(SingleStockAnalyzerService.parseStockCode("000001.SZ"), "000001")
        XCTAssertEqual(SingleStockAnalyzerService.parseStockCode("300750"), "300750")
        XCTAssertEqual(SingleStockAnalyzerService.parseStockCode("688981"), "688981")
        XCTAssertEqual(SingleStockAnalyzerService.parseStockCode("bj830799"), "830799")
        XCTAssertNil(SingleStockAnalyzerService.parseStockCode("12345"))

        XCTAssertEqual(SingleStockAnalyzerService.exchangeAndBoard(code: "600519").board, "上交所主板")
        XCTAssertEqual(SingleStockAnalyzerService.exchangeAndBoard(code: "000001").board, "深交所主板")
        XCTAssertEqual(SingleStockAnalyzerService.exchangeAndBoard(code: "300750").board, "创业板")
        XCTAssertEqual(SingleStockAnalyzerService.exchangeAndBoard(code: "688981").board, "科创板")
        XCTAssertEqual(SingleStockAnalyzerService.exchangeAndBoard(code: "830799").board, "北交所")
    }

    func testInsufficientDataWhenQuoteMissingOrSuspended() {
        let bars = makeMockBars(count: 30)
        // Missing quote
        let r1 = SingleStockAnalyzerService.evaluate(
            code: "600519", name: "贵州茅台", quote: nil, bars: bars,
            dataSource: "无", updatedAt: "--", dataStatus: "缺失",
            paperSummary: nil, liveInitialCapital: nil, liveAvailableCash: nil,
            paperHolding: nil, liveHolding: nil, marketAllow: true
        )
        XCTAssertEqual(r1.conclusion, .insufficientData)
        XCTAssertFalse(r1.hasReliablePricePlan)
        XCTAssertEqual(r1.entryLow, 0.0)

        // Suspended quote (volume == 0)
        let suspQuote = SpotQuote(
            code: "600519", name: "贵州茅台", price: 1500, pctChg: 0, change: 0,
            volume: 0, amount: 0, high: 1500, low: 1500, open: 1500, prevClose: 1500,
            volumeRatio: nil, turnover: nil, pe: nil, pb: nil, totalMv: nil, floatMv: nil
        )
        let r2 = SingleStockAnalyzerService.evaluate(
            code: "600519", name: "贵州茅台", quote: suspQuote, bars: bars,
            dataSource: "腾讯", updatedAt: "10:00", dataStatus: "实时",
            paperSummary: nil, liveInitialCapital: nil, liveAvailableCash: nil,
            paperHolding: nil, liveHolding: nil, marketAllow: true
        )
        XCTAssertEqual(r2.conclusion, .insufficientData)
        XCTAssertTrue(r2.isSuspended)
    }

    func testBuyZoneStopLossTakeProfitAndDualAccountIsolation() {
        let bars = makeMockBars(count: 30, basePrice: 12.0, uptrend: true)
        let lastClose = bars.last!.close
        let quote = SpotQuote(
            code: "000001", name: "平安银行", price: lastClose, pctChg: 1.5, change: 0.2,
            volume: 8_000_000, amount: 1.5e8, high: lastClose + 0.2, low: lastClose - 0.1,
            open: lastClose - 0.05, prevClose: lastClose - 0.2,
            volumeRatio: 1.5, turnover: 3.2, pe: 6.0, pb: 0.6, totalMv: 2e11, floatMv: 2e11
        )
        let paperSum = PaperAccountSummary(
            initialCapital: 10000, cash: 10000, frozen: 0, marketValue: 0,
            total: 10000, floatingPnl: 0, realizedPnl: 0, cumReturnPct: 0,
            drawdownPct: 0, maxDrawdownPct: 0, positionCount: 0, tradeCount: 0,
            winRatePct: 0, profitFactor: 0
        )

        // Unconfigured live capital -> liveSizing must be nil (no fabricated funds)
        let rUnset = SingleStockAnalyzerService.evaluate(
            code: "000001", name: "平安银行", quote: quote, bars: bars,
            dataSource: "东财", updatedAt: "14:00", dataStatus: "实时",
            paperSummary: paperSum, liveInitialCapital: nil, liveAvailableCash: nil,
            paperHolding: nil, liveHolding: nil, marketAllow: true
        )
        XCTAssertTrue(rUnset.hasReliablePricePlan)
        XCTAssertLessThan(rUnset.stopLoss, rUnset.currentPrice)
        XCTAssertGreaterThan(rUnset.takeProfit1, rUnset.currentPrice)
        XCTAssertGreaterThan(rUnset.takeProfit2, rUnset.takeProfit1)
        XCTAssertLessThanOrEqual(rUnset.entryLow, rUnset.entryHigh)
        XCTAssertTrue(rUnset.paperSizing.canBuy100Shares)
        XCTAssertEqual(rUnset.paperSizing.suggestedQty % 100, 0)
        XCTAssertNil(rUnset.liveSizing)

        // Configured live capital -> liveSizing isolated from paperSizing
        let rConfigured = SingleStockAnalyzerService.evaluate(
            code: "000001", name: "平安银行", quote: quote, bars: bars,
            dataSource: "东财", updatedAt: "14:00", dataStatus: "实时",
            paperSummary: paperSum, liveInitialCapital: 100000, liveAvailableCash: 80000,
            paperHolding: nil, liveHolding: nil, marketAllow: true
        )
        XCTAssertNotNil(rConfigured.liveSizing)
        XCTAssertGreaterThan(rConfigured.liveSizing!.suggestedQty, rConfigured.paperSizing.suggestedQty)
    }

    func testDeepSeekFallbackAndWatchlistAlertsAndHistory() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let ds = DeepSeekService(db: db)
        _ = ds.deleteAPIKey()

        let sub = SubScores(trend: 20, volAmt: 15, sector: 12, fundFlow: 10, pattern: 10, riskDeduct: 0)
        let report = await ds.analyzeSingleStock(
            code: "300750", name: "宁德时代", tradeDate: "2026-04-02",
            price: 200, pctChg: 1.5, quantScore: 67, subScores: sub,
            entryLow: 198, entryHigh: 204, stopLoss: 190, takeProfit1: 220,
            conclusion: "不建议买入", marketAdvice: "震荡", reasons: ["站稳20日均线"], riskHints: ["未达80分"]
        )
        XCTAssertEqual(report.origin, .localRule)
        XCTAssertTrue(report.newsNotice.contains("未获取到可靠新闻"))

        let analyzer = SingleStockAnalyzerService(db: db)
        analyzer.addToWatchlist(code: "300750", name: "宁德时代", score: 67, conclusion: "不建议买入", analyzedAt: "2026-04-02 14:30:00")
        XCTAssertTrue(analyzer.isInWatchlist(code: "300750"))
        XCTAssertEqual(analyzer.listWatchlist().count, 1)

        let alerts = SmartAlertService(db: db)
        let ruleRes = alerts.addRule(code: "300750", name: "宁德时代", alertType: .idealEntryZone, targetPrice: 198, conditionNote: "来源：东财（延迟）")
        XCTAssertTrue(ruleRes.ok)
        XCTAssertEqual(alerts.listRules().count, 1)

        let bars = makeMockBars(count: 25, basePrice: 198)
        let quote = SpotQuote(
            code: "300750", name: "宁德时代", price: 200, pctChg: 1.5, change: 3,
            volume: 5_000_000, amount: 1e9, high: 202, low: 197, open: 198, prevClose: 197,
            volumeRatio: 1.2, turnover: 1.5, pe: 20, pb: 3, totalMv: 8e11, floatMv: 7e11
        )
        var eval = SingleStockAnalyzerService.evaluate(
            code: "300750", name: "宁德时代", quote: quote, bars: bars,
            dataSource: "东财", updatedAt: "14:30", dataStatus: "延迟",
            paperSummary: nil, liveInitialCapital: nil, liveAvailableCash: nil,
            paperHolding: nil, liveHolding: nil, marketAllow: true
        )
        eval.aiReport = report
        analyzer.saveAnalysisHistory(eval, tradeDate: "2026-04-02")
        let hist = analyzer.listAnalysisHistory(code: "300750")
        XCTAssertEqual(hist.count, 1)
        XCTAssertEqual(hist[0].finalConclusion, eval.conclusion.rawValue)

        analyzer.removeFromWatchlist(code: "300750")
        XCTAssertFalse(analyzer.isInWatchlist(code: "300750"))
    }
}
