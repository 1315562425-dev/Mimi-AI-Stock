import XCTest
@testable import MimiCore

final class MimiDualStrategyAndLurkTests: XCTestCase {

    private func bar(_ date: String, _ close: Double, pct: Double, vol: Double = 200_000, loFactor: Double = 0.985, hiFactor: Double = 1.015) -> DailyBar {
        DailyBar(
            date: date, open: close * 0.995, high: close * hiFactor, low: close * loFactor,
            close: close, volume: vol, amount: close * vol * 100.0, turnover: 1.8, pctChg: pct
        )
    }

    // 八、002467 历史案例无未来函数逐日回测 + 失败/持续下跌案例对照
    func test002467HistoricalNoLookaheadBacktestAndFailedStocks() throws {
        let db = try MimiDatabase(path: ":memory:")

        // 1) 构造 002467 截止 2026-10-08 的 70 日历史（前期高位 12 元回落至 6.0 元底部震荡，底部略抬高）
        var bars002467: [DailyBar] = []
        for i in 0..<40 {
            let c = 12.0 - 6.0 * Double(i) / 39.0
            bars002467.append(bar(String(format: "2026-08-%02d", (i % 28) + 1), c, pct: -0.8, vol: 120_000))
        }
        for i in 0..<29 {
            let c = 5.9 + 0.15 * sin(Double(i)) + Double(i) * 0.008
            let pct = (i % 3 == 0) ? 1.1 : -0.4
            let v = pct > 0 ? 190_000.0 : 100_000.0
            bars002467.append(bar(String(format: "2026-09-%02d", (i % 28) + 1), c, pct: pct, vol: v))
        }
        bars002467.append(bar("2026-10-08", 6.20, pct: 1.3, vol: 210_000))

        // 严格仅使用截止 2026-10-08 的数据评估（严禁使用未来数据）
        let initEval = LowLurkEngine.evaluate(
            code: "002467", name: "二六三", bars: bars002467,
            sectorRank: 6, sectorPct: 1.2, dataSource: "qfq_hist", dataUpdatedAt: "2026-10-08"
        )
        XCTAssertNotNil(initEval, "002467 在 2026-10-08 应符合低位潜伏入池条件")
        var current = initEval!
        XCTAssertEqual(current.firstFoundDate, "2026-10-08")
        XCTAssertEqual(current.firstFoundPrice, 6.20)
        XCTAssertEqual(current.status, "active")
        LowLurkEngine.upsertPoolAndHistory(db: db, items: [current], tradeDate: "2026-10-08")

        // 2) 模拟随后缩量回撤 ~11%（6.20 -> 5.52），验证不会因短期下跌被自动删除
        let ddDates = ["2026-10-09", "2026-10-12", "2026-10-13"]
        let ddPrices = [5.95, 5.70, 5.52]
        for (d, p) in zip(ddDates, ddPrices) {
            bars002467.append(bar(d, p, pct: -2.2, vol: 90_000))
            if let next = LowLurkEngine.evaluate(
                code: "002467", name: "二六三", bars: bars002467,
                sectorRank: 8, sectorPct: 0.5, existing: current,
                dataSource: "qfq_hist", dataUpdatedAt: d
            ) {
                current = next
                LowLurkEngine.upsertPoolAndHistory(db: db, items: [current], tradeDate: d)
            }
        }
        XCTAssertEqual(current.status, "active", "回撤11%缩量期间应保留观察资格，不自动删除")
        XCTAssertGreaterThanOrEqual(current.maxDrawdownPct, 10.0)

        // 3) 模拟企稳放量走强 -> 结构改善 / 启动预警 -> 突破确认
        let rally: [(String, Double, Double, Double)] = [
            ("2026-10-14", 5.85, 5.9, 260_000),
            ("2026-10-15", 6.10, 4.3, 300_000),
            ("2026-10-16", 6.45, 5.7, 380_000),
            ("2026-10-19", 6.95, 7.7, 520_000)
        ]
        var sawLaunch = false
        for (d, p, pct, v) in rally {
            bars002467.append(bar(d, p, pct: pct, vol: v))
            if let next = LowLurkEngine.evaluate(
                code: "002467", name: "二六三", bars: bars002467,
                sectorRank: 3, sectorPct: 2.5, existing: current,
                dataSource: "qfq_hist", dataUpdatedAt: d
            ) {
                current = next
                if next.stage == .launchWarning || next.stage == .launchConfirmed || next.stage == .structureImproving {
                    sawLaunch = true
                }
                LowLurkEngine.upsertPoolAndHistory(db: db, items: [current], tradeDate: d)
            }
        }
        XCTAssertTrue(sawLaunch)
        let hist = LowLurkEngine.loadHistory(db: db, code: "002467")
        XCTAssertGreaterThanOrEqual(hist.count, 7)
        // 验证历史首日记录未被后续行情篡改
        XCTAssertEqual(hist.last?.tradeDate, "2026-10-08")
        XCTAssertEqual(hist.last?.price, 6.20)

        // 4) 反面案例：持续下跌放量破位 -> 潜伏失效并移入档案（不直接删除）
        var failBars = (0..<60).map { i in
            bar(String(format: "2026-09-%02d", (i % 28) + 1), 8.0 - Double(i) * 0.02, pct: -0.5, vol: 120_000)
        }
        let failInit = LowLurkEngine.evaluate(code: "000999", name: "失败案例", bars: failBars, dataSource: "qfq_hist", dataUpdatedAt: "2026-10-08")
        if let fi = failInit {
            failBars.append(bar("2026-10-09", 5.20, pct: -8.5, vol: 500_000))
            let afterBreak = LowLurkEngine.evaluate(code: "000999", name: "失败案例", bars: failBars, existing: fi, dataSource: "qfq_hist", dataUpdatedAt: "2026-10-09")
            XCTAssertEqual(afterBreak?.stage, .invalidated)
            XCTAssertEqual(afterBreak?.status, "archived")
        }
    }

    // 三 & 九：同花顺主力异动 7 项严格条件（未接入时不伪造）+ 双策略命中
    func testTHSMomentum7ConditionsAndDualStrategyHit() throws {
        let db = try MimiDatabase(path: ":memory:")
        let qValid = SpotQuote(code: "002467", name: "二六三", price: 6.5, pctChg: 3.5, change: 0.22, volume: 300_000, amount: 2.0e8, high: 6.6, low: 6.2, open: 6.3, prevClose: 6.28, volumeRatio: 1.6, turnover: 4.5, pe: nil, pb: nil, totalMv: 8.0e9, floatMv: 7.5e9)
        let qChiNext = SpotQuote(code: "300001", name: "特锐德", price: 20.0, pctChg: 4.0, change: 0.77, volume: 200_000, amount: 4.0e8, high: 20.2, low: 19.2, open: 19.3, prevClose: 19.23, volumeRatio: 1.5, turnover: 3.0, pe: nil, pb: nil, totalMv: 9.0e9, floatMv: 7.0e9)
        let qST = SpotQuote(code: "000001", name: "ST测试", price: 5.0, pctChg: 3.0, change: 0.15, volume: 100_000, amount: 1.2e8, high: 5.1, low: 4.8, open: 4.9, prevClose: 4.85, volumeRatio: 1.4, turnover: 2.0, pe: nil, pb: nil, totalMv: 7.0e9, floatMv: 6.5e9)

        // 1) 未接入 THS 专有字段时，不得伪造完全达标
        let noFeed = THSMomentumStrategyEngine.scan(
            tradeDate: "2026-12-15",
            quotes: [qValid, qChiNext, qST],
            thsIndicatorsByCode: [:],
            lowLurkCodes: ["002467"],
            dataSource: "eastmoney"
        )
        XCTAssertFalse(noFeed.thsFeedAvailable)
        XCTAssertEqual(noFeed.fullMatchedCount, 0)
        XCTAssertEqual(noFeed.items.count, 1) // 创业板与ST已被剔除
        XCTAssertFalse(noFeed.items[0].passedAllTHSConditions)
        XCTAssertTrue(noFeed.items[0].unavailableReason.contains("未接入"))
        XCTAssertTrue(noFeed.items[0].isDualHit)

        // 2) 接入真实 THS 指标（增仓>8%、DDE>0.4%）后才认定完全达标并记录双策略命中
        let withFeed = THSMomentumStrategyEngine.scan(
            tradeDate: "2026-12-15",
            quotes: [qValid, qChiNext, qST],
            thsIndicatorsByCode: ["002467": THSIndicatorInput(mainInflowPct: 9.5, ddeNetVolPct: 0.58, source: "THS_API")],
            lowLurkCodes: ["002467"],
            dataSource: "eastmoney"
        )
        XCTAssertTrue(withFeed.thsFeedAvailable)
        XCTAssertEqual(withFeed.fullMatchedCount, 1)
        XCTAssertTrue(withFeed.items[0].passedAllTHSConditions)

        let dummyLurk = LowLurkItem(
            code: "002467", name: "二六三", firstFoundDate: "2026-10-08", firstFoundPrice: 6.2,
            latestPrice: 6.5, latestPctChg: 3.5, lurkScore: 76.0,
            scoreDims: LowLurkScoreDims(priceAdvantage10: 10, relPosition20: 17, bottomStructure15: 13, volPrice15: 12, maStructure10: 8, sectorStrength10: 6, fundFlow10: 0, catalystFund10: 0),
            stage: .launchWarning, relPos60: 25, relPos120: 22, relPos250: 20,
            supportPrice: 5.8, resistancePrice: 6.6, entryLurkZone: "5.8~6.2", entryBreakoutZone: "6.6~6.8",
            stopLoss: 5.5, tp1: 7.4, tp2: 8.5, rewardRisk: 2.2, suggestedQty: 100,
            invalidCondition: "跌破5.5", reasons: ["底部抬高"], volMaNote: "量比1.6",
            sectorFundNote: "板块第6名", riskHint: "正常", nextSignal: "放量突破",
            trackingDays: 20, maxDrawdownPct: 5.0, status: "active", archiveReason: "",
            dataSource: "qfq", dataUpdatedAt: "2026-12-15"
        )
        THSMomentumStrategyEngine.saveSnapshots(db: db, result: withFeed, lurkItemsByCode: ["002467": dummyLurk])
        let dualRows = (try? db.query("SELECT * FROM dual_strategy_hits")) ?? []
        XCTAssertEqual(dualRows.count, 1)
    }
}
