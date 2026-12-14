import XCTest
@testable import MimiCore

private final class MockV2Keychain: KeychainStoring {
    var map: [String: String] = [:]
    func save(key: String, value: String) -> Bool { map[key] = value; return true }
    func load(key: String) -> String? { map[key] }
    func delete(key: String) -> Bool { map.removeValue(forKey: key); return true }
}

private final class MockV2Transport: DeepSeekHTTPTransport {
    var callCount = 0
    func postJSON(url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> (Data, Int) {
        callCount += 1
        let json = #"{"choices":[{"message":{"content":"{\"bull_reasons\":[\"量价配合\"],\"bear_reasons\":[\"未达80分\"],\"main_risks\":[\"短线回撤\"],\"ai_conclusion\":\"等待回踩\",\"worth_watching\":true,\"worth_buying\":false}"}}],"usage":{"prompt_tokens":80,"completion_tokens":40,"total_tokens":120}}"#
        return (Data(json.utf8), 200)
    }
}

final class MimiSixStageV2Tests: XCTestCase {

    private func makeCandidate(code: String, name: String, score: Double, close: Double = 20.0) -> SelectedCandidate {
        let sub = SubScores(trend: 18, volAmt: 14, sector: 12, fundFlow: 10, pattern: 10, riskDeduct: 0)
        let plan = TradePlan(
            refClose: close, atr14: 0.6, entryLow: close * 0.99, entryHigh: close * 1.02,
            breakoutPrice: close * 1.015, pullbackPrice: close * 0.99,
            stopLoss: close * 0.95, takeProfit: close * 1.10,
            stopPct: 5.0, rewardRisk: 2.0, invalidCondition: "跌破止损",
            suggestedQty: 200, estimatedBuyFee: 5.0, maxPlannedLoss: 190.0
        )
        let detail = StockScoreDetail(
            score: score, hasSignal: score >= 60, reasons: ["均线多头"], riskHints: [],
            noBuyReason: "", subScores: sub, scoreDisclaimer: "测试"
        )
        return SelectedCandidate(
            rank: 1, code: code, name: name, sector: "半导体", tradeDate: "2026-04-02",
            close: close, pctChg: 1.5, amount: 3e8, scoreDetail: detail, tradePlan: plan
        )
    }

    func testTop5AnalyzesBelow80WithoutLoweringFormalThresholdAndRespectsCacheAndBudget() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockV2Keychain()
        let tr = MockV2Transport()
        let mgr = AIProviderManager(db: db, keychain: kc, transport: tr)
        _ = mgr.saveAPIKey("sk-ds-test-1234", for: .deepseek)

        let svc = Top5WatchAnalysisService(db: db, aiManager: mgr)
        // 3 candidates, all < 80 pts -> must analyze all 3 (not pad to 5, not promote to formal)
        let cands = [
            makeCandidate(code: "000001", name: "平安银行", score: 76.0, close: 10.0),
            makeCandidate(code: "600519", name: "贵州茅台", score: 73.0, close: 1500.0),
            makeCandidate(code: "300750", name: "宁德时代", score: 71.0, close: 200.0)
        ]

        let res1 = await svc.analyzeTop5(
            candidates: cands, tradeDate: "2026-04-02",
            dataSource: "东财", dataTime: "15:00", regimeAdvice: "震荡"
        )
        XCTAssertEqual(res1.reports.count, 3)
        XCTAssertFalse(res1.reports.contains(where: \.isFormalPick))
        XCTAssertEqual(tr.callCount, 3)

        // Second call same day & same price -> hits cache (0 new API calls)
        let res2 = await svc.analyzeTop5(
            candidates: cands, tradeDate: "2026-04-02",
            dataSource: "东财", dataTime: "15:00", regimeAdvice: "震荡"
        )
        XCTAssertTrue(res2.reports.allSatisfy(\.fromCache))
        XCTAssertEqual(tr.callCount, 3)

        // Budget exhaustion pauses auto calls explicitly
        var cfg = mgr.loadConfig()
        cfg.dailyCallLimit = 3
        mgr.saveConfig(cfg)
        let c4 = [makeCandidate(code: "688981", name: "中芯国际", score: 78.0, close: 50.0)]
        let resPaused = await svc.analyzeTop5(
            candidates: c4, tradeDate: "2026-04-02",
            dataSource: "东财", dataTime: "15:00", regimeAdvice: "震荡"
        )
        XCTAssertTrue(resPaused.budgetPaused)
        XCTAssertFalse(resPaused.reports[0].budgetPausedNotice.isEmpty)
    }

    func testMarketEnvironmentAndIntradayRadarCooldown() async throws {
        let env = MarketEnvironmentService.evaluate(
            indices: [IndexQuote(code: "000001", name: "上证指数", price: 3200, pctChg: -1.8, change: -58, amount: 4e11)],
            regime: nil, hotSectors: [], spotBreadthSample: []
        )
        XCTAssertNil(env.limitUpCount) // never fabricates limit-up count without full breadth
        XCTAssertTrue(env.sentimentStatus.contains("缺失"))

        let db = try MimiDatabase(path: ":memory:")
        let radar = IntradayRadarService(db: db)
        let targets = [RadarTarget(code: "000001", name: "平安银行", sourceLabel: "实盘持仓", stopLoss: 10.0)]
        let quotes = [
            "000001": SpotQuote(
                code: "000001", name: "平安银行", price: 9.8, pctChg: -3.0, change: -0.3,
                volume: 5e6, amount: 5e7, high: 10.1, low: 9.7, open: 10.0, prevClose: 10.1,
                volumeRatio: 2.0, turnover: 2.0, pe: 6, pb: 0.6, totalMv: 2e11, floatMv: 2e11
            )
        ]
        let ev1 = await radar.evaluateTargets(targets: targets, quotes: quotes, dataSource: "腾讯", dataStatus: "实时")
        XCTAssertFalse(ev1.isEmpty)
        // Immediate repeat within cooldown -> deduplicated
        let ev2 = await radar.evaluateTargets(targets: targets, quotes: quotes, dataSource: "腾讯", dataStatus: "实时")
        XCTAssertTrue(ev2.isEmpty)
    }

    func testModelArenaStrategyLabAndButlerWarnings() throws {
        let db = try MimiDatabase(path: ":memory:")
        let arena = AIModelArenaService(db: db)
        arena.recordPrediction(
            tradeDate: "2026-04-01", code: "000001", name: "平安银行",
            provider: "DeepSeek", modelId: "deepseek-flash", quantScore: 82,
            priceAtPred: 10.0, predictedDirection: "看多", stopLoss: 9.5, takeProfit: 11.0
        )
        arena.recordPrediction(
            tradeDate: "2026-04-01", code: "000002", name: "万科A",
            provider: "DeepSeek", modelId: "deepseek-flash", quantScore: 76,
            priceAtPred: 10.0, predictedDirection: "看多", stopLoss: 9.5, takeProfit: 11.0
        )
        let barsMap: [String: [DailyBar]] = [
            "000001": [DailyBar(date: "2026-04-02", open: 10, high: 10.5, low: 9.9, close: 10.4, volume: 1e6, amount: 1e7)],
            "000002": [DailyBar(date: "2026-04-02", open: 10, high: 10.0, low: 9.4, close: 9.5, volume: 1e6, amount: 1e7)]
        ]
        arena.settlePredictions(barsByCode: barsMap)
        let stats = arena.buildArenaComparison()
        XCTAssertEqual(stats.count, 1)
        XCTAssertEqual(stats[0].settledCount, 2)
        XCTAssertEqual(stats[0].directionAccuracyPct, 50.0, accuracy: 0.1) // preserves both win and loss

        let signals: [SignalHistoryRecord] = (1...6).map { (i: Int) -> SignalHistoryRecord in
            let r1: Double = (i % 2 == 0) ? 2.5 : -1.0
            let r3: Double = (i % 2 == 0) ? 4.0 : -1.5
            let r5: Double = (i % 2 == 0) ? 5.0 : -2.0
            return SignalHistoryRecord(
                id: Int64(i), tradeDate: "2026-03-0\(i)", code: "00000\(i)", name: "测试\(i)",
                sector: "半导体", rank: i, score: 82.0, price: 10.0, entryLow: 9.9, entryHigh: 10.2,
                stopLoss: 9.5, takeProfit: 11.0, reason: "均线多头放量突破",
                ret1d: r1, ret3d: r3, ret5d: r5,
                maxGain5d: 6.0, maxDd5d: -2.0, hitTp: 0, hitSl: 0, entryValid: 1, trackStatus: "settled"
            )
        }
        let lab = SmartTradingButlerService.runStrategyLabExperiment(archetype: .maTrend, signals: signals, minScore: 75.0)
        XCTAssertGreaterThan(lab.tradeCount, 0)

        let alerts = SmartTradingButlerService.evaluateProactiveRiskWarnings(
            paperSummary: nil, paperTrades: [], liveHoldings: [], paperHoldings: [],
            marketEnv: nil, aiCallsUsed: 14, aiCallLimit: 15, aiTokensUsed: 1000, aiTokenLimit: 50000
        )
        XCTAssertTrue(alerts.contains(where: { $0.category == "AI 预算" }))
    }
}
