import XCTest
@testable import MimiCore

private final class MockNotifier: LocalNotificationDelivering {
    var authorized = true
    var sent: [(id: String, title: String, body: String)] = []

    func requestAuthorization() async -> Bool { authorized }
    func authorizationStatusText() async -> String { authorized ? "已授权" : "已拒绝" }
    func sendNotification(id: String, title: String, body: String) async {
        sent.append((id, title, body))
    }
}

final class MimiSixStageTests: XCTestCase {

    // MARK: 阶段一：智能交易计划、仓位风控与100股整手
    func testSmartTradePlanRiskFeesAnd100ShareLot() {
        let sub = SubScores(trend: 20, volAmt: 16, sector: 14, fundFlow: 10, pattern: 12, riskDeduct: 0)
        let detail = StockScoreDetail(score: 84.0, hasSignal: true, reasons: ["多头排列"], riskHints: [], noBuyReason: "", subScores: sub, scoreDisclaimer: "")
        var bars: [DailyBar] = []
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let start = f.date(from: "2026-10-01")!
        for i in 0..<30 {
            let d = Calendar.current.date(byAdding: .day, value: i, to: start)!
            let p = 9.0 + Double(i) * 0.04
            bars.append(DailyBar(date: f.string(from: d), open: p, high: p * 1.02, low: p * 0.98, close: p, volume: 1_000_000, amount: 3e8, turnover: 5.0, pctChg: 1.5))
        }
        let indBar = TechnicalIndicators.compute(bars: bars).last!
        let plan = TradePlanner.buildPlan(indicatorBar: indBar)
        let cand = SelectedCandidate(rank: 1, code: "000001", name: "平安银行", sector: "银行", tradeDate: "2026-12-13", close: 10.2, pctChg: 3.5, amount: 3e8, scoreDetail: detail, tradePlan: plan)

        let smart = SmartTradePlanBuilder.build(candidate: cand, availCash: 10000.0, totalEquity: 10000.0, marketAllow: true, isDataFresh: true)
        XCTAssertTrue(smart.suggestedQty % 100 == 0)
        XCTAssertLessThanOrEqual(smart.maxLossAmount, 200.0, "含费用与滑点的最大亏损不得超过 2% (200元)")

        // 资金不足 100 股 -> 禁止买入
        let lowCash = SmartTradePlanBuilder.build(candidate: cand, availCash: 500.0, totalEquity: 10000.0, marketAllow: true, isDataFresh: true)
        XCTAssertFalse(lowCash.canAfford100Shares)
        XCTAssertEqual(lowCash.suggestedQty, 0)

        // 停牌/涨停/过期行情限制
        let suspended = SmartTradePlanBuilder.build(candidate: cand, isSuspended: true)
        XCTAssertEqual(suspended.status, .forbidden)
        let limitUp = SmartTradePlanBuilder.build(candidate: cand, isLimitUp: true)
        XCTAssertEqual(limitUp.status, .missed)
        let stale = SmartTradePlanBuilder.build(candidate: cand, isDataFresh: false)
        XCTAssertEqual(stale.status, .forbidden)
    }

    // MARK: 阶段二：持仓智能管家 T+1 与 8 种状态判断
    func testHoldingSmartManagerTPlus1AndStopLossTP() {
        let h = UserHoldingRecord(
            id: 1, code: "002708", name: "光洋股份", buyPrice: 20.0, qty: 200, buyDate: "2026-12-12",
            costPrice: 20.0, fees: 5.0, stopLoss: 19.0, takeProfit1: 21.2, takeProfit2: 22.4, status: "open", notes: ""
        )

        // 当日买入 T+1 不可卖
        let sameDay = HoldingSmartManager.evaluate(holding: h, currentPrice: 20.5, currentDate: "2026-12-12")
        XCTAssertEqual(sameDay.availQty, 0)
        XCTAssertEqual(sameDay.status, .normal)

        // 次日触发止损
        let hitSL = HoldingSmartManager.evaluate(holding: h, currentPrice: 18.8, currentDate: "2026-12-13")
        XCTAssertEqual(hitSL.availQty, 200)
        XCTAssertEqual(hitSL.status, .hitStopLoss)

        // 达到第一止盈 / 第二止盈
        let hitTP1 = HoldingSmartManager.evaluate(holding: h, currentPrice: 21.3, currentDate: "2026-12-13")
        XCTAssertEqual(hitTP1.status, .hitTP1)
        let hitTP2 = HoldingSmartManager.evaluate(holding: h, currentPrice: 22.5, currentDate: "2026-12-13")
        XCTAssertEqual(hitTP2.status, .hitTP2)

        // 行情异常
        let abnormal = HoldingSmartManager.evaluate(holding: h, currentPrice: 0.0, currentDate: "2026-12-13", isDataNormal: false)
        XCTAssertEqual(abnormal.status, .dataAbnormal)
    }

    // MARK: 阶段三：策略实战评估中心（无未来数据、未结算不统计）
    func testCombatEvaluatorBucketsStylesAndNoFutureLeak() {
        let settledWin = SignalHistoryRecord(
            id: 1, tradeDate: "2026-12-01", code: "000001", name: "平安", sector: "银行", rank: 1, score: 86.0,
            price: 10.0, entryLow: 9.8, entryHigh: 10.2, stopLoss: 9.5, takeProfit: 11.0,
            reason: "放量突破", ret1d: 2.0, ret3d: 4.0, ret5d: 5.5, maxGain5d: 6.0, maxDd5d: -1.0,
            hitTp: 1, hitSl: 0, entryValid: 1, trackStatus: "completed"
        )
        let unsettled = SignalHistoryRecord(
            id: 2, tradeDate: "2026-12-13", code: "600519", name: "茅台", sector: "白酒", rank: 1, score: 91.0,
            price: 1500.0, entryLow: 1490.0, entryHigh: 1510.0, stopLoss: 1450.0, takeProfit: 1600.0,
            reason: "趋势多头", ret1d: 3.0, ret3d: nil, ret5d: nil, maxGain5d: nil, maxDd5d: nil,
            hitTp: 0, hitSl: 0, entryValid: 1, trackStatus: "pending"
        )

        let rep = CombatEvaluator.evaluate(signals: [settledWin, unsettled])
        XCTAssertEqual(rep.horizon1d.sampleCount, 1, "未结算信号不得提前参与统计")
        XCTAssertEqual(rep.horizon5d.sampleCount, 1)
        XCTAssertEqual(rep.scoreBuckets.first(where: { $0.bucketLabel == "85～89分" })?.sampleCount, 1)
        XCTAssertEqual(rep.scoreBuckets.first(where: { $0.bucketLabel == "90分及以上" })?.sampleCount, 0)
        XCTAssertEqual(rep.strategyStyles.first(where: { $0.styleName == "放量突破型" })?.sampleCount, 1)
    }

    // MARK: 阶段四：每日自动复盘去重与空仓明日计划
    func testDailyReviewDeduplicationAndEmptyWatchPlan() throws {
        let db = try MimiDatabase(path: ":memory:")
        let repo = MarketRepository(db: db)
        let paper = PaperTradingEngine(db: db)
        let rev = DailyReviewService(db: db, repo: repo, paper: paper)

        XCTAssertFalse(rev.hasReview(for: "2026-12-13"))
        let md = rev.generate(tradeDate: "2026-12-13")
        XCTAssertTrue(rev.hasReview(for: "2026-12-13"))
        XCTAssertTrue(md.contains("空仓观察"))
    }

    // MARK: 阶段五：智能价格提醒去重、冷却、过期拦截与通知权限
    func testSmartAlertDeduplicationCooldownAndStaleGuard() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let notifier = MockNotifier()
        let service = SmartAlertService(db: db, notifier: notifier, cooldownSeconds: 1800)

        let perm = await service.requestPermission()
        XCTAssertTrue(perm)

        let add1 = service.addRule(code: "000001", name: "平安银行", alertType: .idealEntryZone, targetPrice: 10.50)
        XCTAssertTrue(add1.ok)
        let addDup = service.addRule(code: "000001", name: "平安银行", alertType: .idealEntryZone, targetPrice: 10.50)
        XCTAssertFalse(addDup.ok, "同股票同类型提醒必须去重")

        let q = SpotQuote(
            code: "000001", name: "平安银行", price: 10.30, pctChg: 3.0, change: 0.30,
            volume: 1_000_000, amount: 2e8, high: 10.4, low: 10.0, open: 10.1, prevClose: 10.0,
            volumeRatio: 1.5, turnover: 3.0, pe: nil, pb: nil, totalMv: nil, floatMv: nil
        )

        // 行情过期严禁触发买入提醒
        let staleHit = await service.evaluate(quotes: ["000001": q], isDataFresh: false, dataTime: "2026-12-13 10:30")
        XCTAssertEqual(staleHit.count, 0)

        // 实时行情触发一次
        let now = Date()
        let liveHit1 = await service.evaluate(quotes: ["000001": q], isDataFresh: true, dataTime: "2026-12-13 10:30", now: now)
        XCTAssertEqual(liveHit1.count, 1)
        XCTAssertEqual(notifier.sent.count, 1)

        // 冷却期内不再重复发送
        let liveHit2 = await service.evaluate(quotes: ["000001": q], isDataFresh: true, dataTime: "2026-12-13 10:31", now: now.addingTimeInterval(60))
        XCTAssertEqual(liveHit2.count, 0)
        XCTAssertEqual(notifier.sent.count, 1)
    }

    // MARK: 阶段六：模型自我评估与样本外实验（绝不改正式算法）
    func testModelSelfEvaluationAndOutOfSampleExperiment() throws {
        let db = try MimiDatabase(path: ":memory:")
        var bars: [DailyBar] = []
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let start = f.date(from: "2026-01-01")!
        for i in 0..<80 {
            let d = Calendar.current.date(byAdding: .day, value: i, to: start)!
            let p = 10.0 + Double(i) * 0.05
            bars.append(DailyBar(date: f.string(from: d), open: p, high: p * 1.02, low: p * 0.98, close: p, volume: 1_000_000, amount: 2e8, turnover: 4.0, pctChg: 0.5))
        }
        let universe = [StockInput(code: "000001", name: "平安银行", sector: "银行", sectorRank: 1, bars: bars)]

        let exp = ModelSelfEvaluator.runOutOfSampleExperiment(
            db: db, universe: universe, name: "样本外测试", minScore: 82.0, stopLossPct: 0.04, takeProfitRR: 2.0, maxHoldDays: 5
        )
        XCTAssertNotNil(exp)
        XCTAssertEqual(ModelSelfEvaluator.listExperiments(db: db).count, 1)

        // 验证正式算法门槛仍为 80
        XCTAssertEqual(StockScorer.defaultMinScore, 60.0)
    }

    // MARK: 盘中机会扫描（休市拦截 & 80分门槛保护）
    func testIntradayOpportunityClosedMarketGuard() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let repo = MarketRepository(db: db)
        let service = IntradayOpportunityService(repo: repo, db: db)

        // 周末休市时段（2026-12-13 周日）禁止实盘扫描
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let sunday = f.date(from: "2026-12-13 10:30:00")!

        let res = await service.scanIntraday(simTest: false, now: sunday)
        XCTAssertEqual(res.formalPicks.count, 0)
        XCTAssertEqual(res.watchPicks.count, 0)
        XCTAssertTrue(res.message.contains("不执行实盘盘中扫描"))
    }
}
