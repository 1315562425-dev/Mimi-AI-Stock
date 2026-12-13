import XCTest
@testable import MimiCore

final class MimiBatchDTests: XCTestCase {

    private func makeSampleStock(code: String, name: String, drift: Double = 0.008) -> StockInput {
        var bars: [DailyBar] = []
        var c = 10.0
        for i in 0..<80 {
            let prev = c
            c = MarketRules.roundPrice(prev * (1.0 + drift + (i % 3 == 0 ? 0.005 : -0.002)))
            let o = prev
            let h = MarketRules.roundPrice(max(o, c) * 1.015)
            let l = MarketRules.roundPrice(min(o, c) * 0.99)
            let day = String(format: "2026-%02d-%02d", 6 + (i / 28), 1 + (i % 28))
            bars.append(DailyBar(
                date: day, open: o, high: h, low: l, close: c,
                volume: 2_000_000, amount: 2_000_000 * c, turnover: 5.5,
                pctChg: ((c / prev - 1.0) * 100.0)
            ))
        }
        return StockInput(code: code, name: name, sector: "半导体", sectorRank: 2, bars: bars)
    }

    func testBacktestABCAndNoFutureLeak() {
        let u = [
            makeSampleStock(code: "000001", name: "平安银行", drift: 0.009),
            makeSampleStock(code: "300750", name: "宁德时代", drift: 0.006),
        ]
        let outcomes = BacktestEngine.compareABC(universe: u)
        XCTAssertEqual(outcomes.count, 3)
        XCTAssertEqual(outcomes.map { $0.metrics.strategyKey }, ["A", "B", "C"])
        for out in outcomes {
            XCTAssertGreaterThan(out.metrics.finalEquity, 0)
            // 验证所有成交均严格满足 T+1 (buyDate > signalDate, sellDate > buyDate)
            for tr in out.trades {
                XCTAssertGreaterThan(tr.buyDate, tr.signalDate)
                XCTAssertGreaterThan(tr.sellDate, tr.buyDate)
                XCTAssertEqual(tr.qty % 100, 0)
            }
        }
    }

    func testEvaluatorThreeWaySeparationAndDailyReview() throws {
        let db = try MimiDatabase(path: ":memory:")
        let repo = MarketRepository(db: db)
        let paper = PaperTradingEngine(db: db)

        let sig = SignalHistoryRecord(
            id: 1, tradeDate: "2026-12-01", code: "000001", name: "平安银行", sector: "银行",
            rank: 1, score: 85.0, price: 10.0, entryLow: 9.9, entryHigh: 10.2,
            stopLoss: 9.5, takeProfit: 11.0, reason: "多头",
            ret1d: 1.5, ret3d: 3.0, ret5d: 5.0, maxGain5d: 6.0, maxDd5d: -1.0,
            hitTp: 0, hitSl: 0, entryValid: 1, trackStatus: "completed"
        )
        let report = StrategyEvaluator.evaluate(signals: [sig], paperSummary: paper.summary())
        XCTAssertEqual(report.theoretical.tracked, 1)
        XCTAssertEqual(report.plannedSim.eligible, 1)
        XCTAssertEqual(report.actualPaper.tradeCount, 0, "理论信号不得混入模拟实盘成交")

        let review = DailyReviewService(db: db, repo: repo, paper: paper)
        let md = review.generate(tradeDate: "2026-12-11")
        XCTAssertTrue(md.contains("咪咪 AI 选股每日复盘报告"))
        XCTAssertNotNil(review.latestReport())
    }

    func testIntradayMonitorSessionGuardAndLHBParser() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let repo = MarketRepository(db: db)
        let monitor = IntradayMonitorService(repo: repo, db: db)

        // 周末休市禁止触发真实盘中信号
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let sunday = cal.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 10, minute: 0))!
        let blocked = await monitor.scan(simTest: false, now: sunday)
        XCTAssertFalse(blocked.ok)
        XCTAssertTrue(blocked.blocked)

        let lhbJSON = """
        {"result":{"data":[{"SECURITY_CODE":"000001","SECURITY_NAME_ABBR":"平安银行","TRADE_DATE":"2026-12-11 00:00:00","CLOSE_PRICE":12.1,"CHANGE_RATE":9.98,"BILLBOARD_NET_AMT":50000000.0,"EXPLANATION":"日涨幅偏离值达7%"}]}}
        """.data(using: .utf8)!
        let parsed = try LHBAnalyzerService.parseEastmoneyLHB(data: lhbJSON)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].conclusion, "偏积极")
    }
}
