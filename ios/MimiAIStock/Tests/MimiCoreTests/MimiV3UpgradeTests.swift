import XCTest
@testable import MimiCore

final class MimiV3UpgradeTests: XCTestCase {

    private func makeBar(date: String, close: Double, pctChg: Double, amount: Double = 2.5e8, volume: Double = 200_000) -> DailyBar {
        DailyBar(
            date: date,
            open: close * 0.99,
            high: close * 1.02,
            low: close * 0.98,
            close: close,
            volume: volume,
            amount: amount,
            turnover: 3.5,
            pctChg: pctChg
        )
    }

    private func makeUptrendBars(count: Int = 35, endClose: Double = 15.0) -> [DailyBar] {
        (0..<count).map { i in
            let c = endClose * (0.85 + 0.15 * Double(i) / Double(max(1, count - 1)))
            return makeBar(date: String(format: "2026-11-%02d", (i % 28) + 1), close: c, pctChg: 1.8)
        }
    }

    // 1 & 2 & 3: 统一数据中心 + L5>=80追溯 + 正式精选未通过原因
    func testUnifiedStockDataCenterAndL5Traceability() throws {
        let db = try MimiDatabase(path: ":memory:")
        let bars = makeUptrendBars(count: 35, endClose: 20.0)
        let ind = TechnicalIndicators.compute(bars: bars).last!
        let plan = TradePlan(
            refClose: 20.0, atr14: 0.5, entryLow: 19.2, entryHigh: 20.2,
            breakoutPrice: 20.2, pullbackPrice: 19.2, stopLoss: 18.5, takeProfit: 23.0,
            stopPct: 7.5, rewardRisk: 2.0, invalidCondition: "跌破18.5",
            suggestedQty: 100, estimatedBuyFee: 5.0, maxPlannedLoss: 150.0
        )

        let goodDetail = StockScoreDetail(
            score: 85.0, hasSignal: true, reasons: ["放量突破"], riskHints: [], noBuyReason: "",
            subScores: SubScores(trend: 30, volAmt: 22, sector: 8, fundFlow: 0, pattern: 22, riskDeduct: 0),
            scoreDisclaimer: "test"
        )
        let stDetail = StockScoreDetail(
            score: 84.0, hasSignal: true, reasons: ["突破"], riskHints: ["ST风险"], noBuyReason: "",
            subScores: SubScores(trend: 30, volAmt: 22, sector: 8, fundFlow: 0, pattern: 22, riskDeduct: 0),
            scoreDisclaimer: "test"
        )
        let c1 = SelectedCandidate(rank: 1, code: "600519", name: "贵州茅台", sector: "白酒", tradeDate: "2026-12-14", close: 20.0, pctChg: 2.1, amount: 5e8, scoreDetail: goodDetail, tradePlan: plan)
        let c2 = SelectedCandidate(rank: 2, code: "000001", name: "ST测试", sector: "银行", tradeDate: "2026-12-14", close: 10.0, pctChg: 1.5, amount: 2e8, scoreDetail: stDetail, tradePlan: plan)

        let entities = UnifiedStockDataCenter.build(
            tradeDate: "2026-12-14",
            candidates: [c1, c2],
            strategyHitsByCode: ["600519": [], "000001": []],
            safeBuyByCode: [:],
            potentialCodes: [],
            industryByCode: [:],
            hotRankMap: ["白酒": 2],
            previousScores: ["600519": 81.0],
            dataSource: "eastmoney",
            dataUpdatedAt: "2026-12-14 15:00:00",
            dataStatus: "实时",
            isDataExpired: false
        )
        UnifiedStockDataCenter.save(db: db, tradeDate: "2026-12-14", entities: entities)
        let loaded = UnifiedStockDataCenter.loadLatest(db: db)
        XCTAssertEqual(loaded.entities.count, 2)
        XCTAssertEqual(loaded.entities.filter { $0.isFormalPick }.map { $0.code }, ["600519"])

        let traces = UnifiedStockDataCenter.traceL5Stocks(entities: loaded.entities)
        XCTAssertEqual(traces.count, 2)
        let stTrace = traces.first { $0.code == "000001" }
        XCTAssertNotNil(stTrace)
        XCTAssertFalse(stTrace!.passedFormalPick)
        XCTAssertTrue(stTrace!.notFormalReason.contains("ST"))
    }

    // 4 & 5: 安心买入与潜力观察严格收紧
    func testTightenedSafeBuyAndPotentialPool() {
        let bars = makeUptrendBars(count: 35, endClose: 20.0)
        let ind = TechnicalIndicators.compute(bars: bars).last!
        let plan = TradePlan(
            refClose: 20.0, atr14: 0.5, entryLow: 18.0, entryHigh: 18.5,
            breakoutPrice: 18.5, pullbackPrice: 18.0, stopLoss: 17.0, takeProfit: 22.0,
            stopPct: 15.0, rewardRisk: 2.5, invalidCondition: "跌破17.0",
            suggestedQty: 100, estimatedBuyFee: 5.0, maxPlannedLoss: 300.0
        )

        // 追高 + 数据过期应被禁止进入安心买入
        let chasingAssess = SafeBuyResearchEngine.assess(
            code: "600000", name: "浦发银行", indicatorBar: ind, tradePlan: plan,
            sectorRank: 3, rsDiffPct: 3.0, hasMajorRisk: false,
            quantScore: 82.0, sectorPct: 1.5, isDataExpired: true, isDataMissing: false, barsCount: 35
        )
        XCTAssertFalse(chasingAssess.canBuy)
        XCTAssertEqual(chasingAssess.rating, "C")

        // 潜力池：板块退潮或评分不足允许为空，不凑数
        let potReceding = PotentialPoolEngine.evaluate(
            indicatorBar: ind, code: "600000", name: "浦发银行", sectorRank: 18, rs20d: 3.0,
            quantScore: 68.0, hasValidStrategySignal: true, sectorPct: -2.5, isDataExpired: false
        )
        XCTAssertNil(potReceding)
    }

    // 9: 8维度评分不编造资金分
    func testEightDimensionQuantScoreNoFakeFundFlow() {
        let detail = StockScoreDetail(
            score: 76.0, hasSignal: true, reasons: ["趋势向上"], riskHints: [], noBuyReason: "",
            subScores: SubScores(trend: 28, volAmt: 20, sector: 8, fundFlow: 9, pattern: 20, riskDeduct: 0),
            scoreDisclaimer: "test"
        )
        let report = StockScorer.buildDetailedReport(
            detail: detail, hasFundFlowData: false, isDataExpired: false, barsCount: 60, previousScore: 72.0
        )
        XCTAssertEqual(report.dimensions.count, 8)
        let fundDim = report.dimensions.first { $0.name == "资金数据" }
        XCTAssertNotNil(fundDim)
        XCTAssertEqual(fundDim?.score, 0.0)
        XCTAssertFalse(fundDim?.missingData.isEmpty ?? true)
        XCTAssertEqual(report.scoreDelta, 4.0)
    }

    // 5: 候补观察结构化结论
    func testStructuredWatchConclusion() {
        let entity = UnifiedStockEntity(
            tradeDate: "2026-12-14", code: "000858", name: "五粮液",
            price: 150.0, pctChg: 1.2, amount: 1e9, turnover: 1.5,
            quantScore: 77.5, l5Score: 77.5, scoreReport: nil,
            strategySignals: ["强势回踩"], resonanceCount: 1, candidateRank: 3,
            poolStates: [.backupWatch], isFormalPick: false, isTop5: true, isPotential: false,
            safeBuyRating: "B", safeBuyCanBuy: false, riskVetoReason: "",
            notFormalReason: "量化评分 77.5 分未达到 80 分正式精选门槛",
            dataSource: "eastmoney", dataUpdatedAt: "2026-12-14 15:00:00", dataStatus: "实时",
            isDataExpired: false, isDataMissing: false, industryMapping: .unavailable
        )
        let sc = StructuredWatchConclusion.buildFromQuant(entity: entity)
        XCTAssertEqual(sc.technicalDirection, "偏多")
        XCTAssertFalse(sc.realtimeConfirmed)
        XCTAssertFalse(sc.missingConditions.isEmpty)
        XCTAssertTrue(sc.nextWatchCondition.contains("80"))
    }

    // 10 & 11: 市场情绪缺失不填充假数据 & 板块热度
    func testMarketSentimentMissingBoardFeedNotFaked() {
        let quotes = [
            SpotQuote(code: "600519", name: "贵州茅台", price: 1500, pctChg: 3.5, change: 50.0, volume: 10000, amount: 5e9, high: 1510, low: 1455, open: 1460, prevClose: 1450, volumeRatio: 1.2, turnover: 0.5, pe: nil, pb: nil, totalMv: nil, floatMv: 1e12),
            SpotQuote(code: "000001", name: "平安银行", price: 10.0, pctChg: -3.2, change: -0.33, volume: 20000, amount: 2e8, high: 10.4, low: 9.9, open: 10.3, prevClose: 10.33, volumeRatio: 0.9, turnover: 0.4, pe: nil, pb: nil, totalMv: nil, floatMv: 2e11)
        ]
        let sd = MarketSentimentEngine.compute(
            quotes: quotes, prevTotalTurnoverYi: 50.0,
            industrySectors: [], conceptSectors: [],
            source: "eastmoney", statTime: "2026-12-14 15:00:00"
        )
        XCTAssertEqual(sd.upCount, 1)
        XCTAssertEqual(sd.downCount, 1)
        XCTAssertNil(sd.consecutiveBoardCount)
        XCTAssertNil(sd.brokenBoardCount)
        XCTAssertFalse(sd.boardFeedMeta.isValid)
    }

    // 12: 同花顺口径持仓成本、摊薄成本与今日盈亏
    func testTHSCalculationAndTodayPnl() throws {
        let db = try MimiDatabase(path: ":memory:")
        let ledger = TradeLedgerService(db: db)
        try ledger.updateInitialCapital(accountType: .paper, newCapital: 100_000)

        _ = try ledger.addTrade(
            accountType: .paper, code: "600519", name: "贵州茅台", side: .buy,
            tradeDate: "2026-12-10", tradeTime: "10:00:00", price: 100.0, qty: 200,
            reason: "测试买入", stopLoss: 90, takeProfit: 120
        )
        _ = try ledger.addTrade(
            accountType: .paper, code: "600519", name: "贵州茅台", side: .sell,
            tradeDate: "2026-12-11", tradeTime: "10:30:00", price: 110.0, qty: 100,
            reason: "部分止盈"
        )
        let outcome = ledger.replayAccount(
            accountType: .paper,
            quotes: ["600519": (price: 112.0, pctChg: 1.82)],
            asOfDate: "2026-12-14"
        )
        XCTAssertEqual(outcome.positions.count, 1)
        let pos = outcome.positions[0]
        XCTAssertEqual(pos.qty, 100)
        XCTAssertEqual(pos.availQty, 100)
        // 摊薄成本应低于持仓成本（因为部分止盈盈利了）
        XCTAssertLessThan(pos.dilutedCostPrice, pos.costPrice)
        XCTAssertGreaterThan(pos.buyAmount, 0)
        XCTAssertGreaterThan(pos.sellAmount, 0)
    }

    // 13: 自选股自动分类（单一主分类、数据不足不进安心买入、移出不误删持仓）
    func testWatchlistCenterMultiCategoryAndSafeRemoval() throws {
        let db = try MimiDatabase(path: ":memory:")
        let ledger = TradeLedgerService(db: db)
        _ = try ledger.addTrade(accountType: .paper, code: "600519", name: "贵州茅台", side: .buy, tradeDate: "2026-12-10", tradeTime: "10:00:00", price: 50.0, qty: 100)

        let wl = WatchlistCenterService(db: db)
        wl.addStock(code: "600519", name: "贵州茅台", source: "首页", category: .otherWatch, quantScore: 0)
        XCTAssertEqual(wl.listAll().count, 1)

        // 数据不足（K线<25）禁止归入安心买入
        let insufficient = WatchlistCenterService.classify(
            code: "600519", name: "贵州茅台", quote: nil, bars: [],
            sectorRank: 1, sectorPct: 2.0,
            dataSource: "eastmoney", dataUpdatedAt: "2026-12-14 15:00:00", isDataExpired: false
        )
        XCTAssertEqual(insufficient.category, .otherWatch)

        // ST股自动归入风险预警
        let stClass = WatchlistCenterService.classify(
            code: "000001", name: "ST测试", quote: nil, bars: makeUptrendBars(count: 35, endClose: 10.0),
            sectorRank: 1, sectorPct: 2.0,
            dataSource: "eastmoney", dataUpdatedAt: "2026-12-14 15:00:00", isDataExpired: false
        )
        XCTAssertEqual(stClass.category, .riskWarning)

        let changed = wl.applyClassification(code: "600519", name: "贵州茅台", result: insufficient)
        XCTAssertFalse(changed)

        wl.removeStock(code: "600519")
        XCTAssertEqual(wl.listAll().count, 0)
        // 确认未误删交易账本中的持仓记录
        let outcome = ledger.replayAccount(accountType: .paper, quotes: [:], asOfDate: "2026-12-14")
        XCTAssertEqual(outcome.positions.count, 1)
    }

    // 二、28项投研报告四类信息区分与畸形返回兜底
    func test28ItemEvidenceTypesAndBadFormatFallback() async throws {
        let db = try MimiDatabase(path: ":memory:")
        final class MockTransport: DeepSeekHTTPTransport {
            func postJSON(url: URL, headers: [String : String], body: Data, timeout: TimeInterval) async throws -> (Data, Int) {
                let badJson = #"{"model":"deepseek-v4-pro","choices":[{"message":{"content":"非JSON纯文本回答"}}],"usage":{"prompt_tokens":50,"completion_tokens":20,"total_tokens":70}}"#
                return (Data(badJson.utf8), 200)
            }
            func getJSON(url: URL, headers: [String : String], timeout: TimeInterval) async throws -> (Data, Int) {
                return (Data("{}".utf8), 200)
            }
        }
        final class V3MockKeychain: KeychainStoring {
            private var store: [String: String] = [:]
            func save(key: String, value: String) -> Bool { store[key] = value; return true }
            func load(key: String) -> String? { store[key] }
            func delete(key: String) -> Bool { store.removeValue(forKey: key); return true }
        }
        let mgr = AIProviderManager(db: db, keychain: V3MockKeychain(), transport: MockTransport())
        _ = mgr.saveAPIKey("sk-ds-test", for: .deepseek)
        mgr.setProviderEnabled(.deepseek, enabled: true)
        mgr.setProviderEnabled(.openai, enabled: false)
        mgr.setProviderEnabled(.gemini, enabled: false)

        let orch = JointResearchOrchestrator(db: db, aiManager: mgr)
        let ctx = JointResearchStockContext(
            code: "600519", name: "贵州茅台", tradeDate: "2026-12-14",
            price: 1500.0, pctChg: 1.5, amount: 5.0e9, sector: "白酒",
            quantScore: 78.0, quantConclusion: "趋势偏多", marketEnv: "震荡",
            maStructure: "MA5 1490.00 / MA10 1480.00 / MA20 1460.00 / MA60 1420.00",
            volRatio: "1.25", turnover: "0.45%", relativeStrength: "20日 +4.20%",
            entryLow: 1470.0, entryHigh: 1505.0, pullbackPrice: 1470.0, breakoutPrice: 1510.0,
            stopLoss: 1440.0, takeProfit1: 1580.0, takeProfit2: 1650.0,
            rewardRisk: 2.1, suggestedQty: 100, invalidCondition: "跌破1440.00",
            dataSource: "eastmoney", dataTimestamp: "2026-12-14 15:00:00"
        )
        let rep = await orch.researchStock(context: ctx, selectedModels: [.deepseek], forceRefresh: true)
        XCTAssertTrue(rep.researchMode.contains("单模型研究"))
        XCTAssertEqual(rep.itemEvidences?.count, 28)
        let item1 = rep.itemEvidences?.first { $0.itemNumber == 1 }
        XCTAssertEqual(item1?.infoType, .objectiveData)
        XCTAssertTrue(item1?.value.contains("1500.00") == true)
        let item10 = rep.itemEvidences?.first { $0.itemNumber == 10 }
        XCTAssertEqual(item10?.infoType, .unavailable)
        let hist = orch.listHistory(code: "600519")
        XCTAssertEqual(hist.count, 1)
    }

    // 7: DeepSeek 默认 Pro 且禁止静默降级
    func testDeepSeekDefaultProConfig() {
        let cfg = DeepSeekBudgetConfig()
        XCTAssertEqual(cfg.model, DeepSeekModelOption.pro.rawValue)
        XCTAssertFalse(cfg.autoAnalyzeFormalPicks)
    }

    // 统一 80 分门槛边界测试：71 / 72 / 79 / 80 / 90+重大风险 / 80+买点不合适 / 80+行情过期 / 80+数据缺失
    func testUnified80PointThresholdAllBoundaryCases() {
        let bars = makeUptrendBars(count: 35, endClose: 20.0)
        let ind = TechnicalIndicators.compute(bars: bars).last!
        let goodPlan = TradePlan(
            refClose: 20.0, atr14: 0.4, entryLow: 19.8, entryHigh: 20.4,
            breakoutPrice: 20.3, pullbackPrice: 19.8, stopLoss: 19.0, takeProfit: 22.5,
            stopPct: 5.0, rewardRisk: 2.5, invalidCondition: "跌破19.0",
            suggestedQty: 100, estimatedBuyFee: 5.0, maxPlannedLoss: 140.0
        )

        for score in [71.0, 72.0, 79.0] {
            let sb = SafeBuyResearchEngine.assess(
                code: "600519", name: "贵州茅台", indicatorBar: ind, tradePlan: goodPlan,
                sectorRank: 2, rsDiffPct: 3.0, hasMajorRisk: false,
                quantScore: score, sectorPct: 1.5, isDataExpired: false, isDataMissing: false, barsCount: 35
            )
            XCTAssertFalse(sb.canBuy, "评分 \(score) 不得进入安心买入")
        }

        // 80 分且各项达标 -> 可通过安心买入
        let sb80 = SafeBuyResearchEngine.assess(
            code: "600519", name: "贵州茅台", indicatorBar: ind, tradePlan: goodPlan,
            sectorRank: 2, rsDiffPct: 3.0, hasMajorRisk: false,
            quantScore: 80.0, sectorPct: 1.5, isDataExpired: false, isDataMissing: false, barsCount: 35
        )
        XCTAssertTrue(sb80.canBuy)

        // 90 分但存在重大风险 -> 一票否决
        let sb90Risk = SafeBuyResearchEngine.assess(
            code: "600519", name: "贵州茅台", indicatorBar: ind, tradePlan: goodPlan,
            sectorRank: 2, rsDiffPct: 3.0, hasMajorRisk: true, majorRiskNote: "重大公告风险",
            quantScore: 90.0, sectorPct: 1.5, isDataExpired: false, isDataMissing: false, barsCount: 35
        )
        XCTAssertFalse(sb90Risk.canBuy)
        XCTAssertEqual(sb90Risk.rating, "C")

        // 80 分但买点追高（entryHigh 远低于现价 20.0）
        let badEntryPlan = TradePlan(
            refClose: 20.0, atr14: 0.4, entryLow: 17.5, entryHigh: 18.0,
            breakoutPrice: 18.0, pullbackPrice: 17.5, stopLoss: 16.5, takeProfit: 22.5,
            stopPct: 17.5, rewardRisk: 2.5, invalidCondition: "跌破16.5",
            suggestedQty: 100, estimatedBuyFee: 5.0, maxPlannedLoss: 150.0
        )
        let sb80BadEntry = SafeBuyResearchEngine.assess(
            code: "600519", name: "贵州茅台", indicatorBar: ind, tradePlan: badEntryPlan,
            sectorRank: 2, rsDiffPct: 3.0, hasMajorRisk: false,
            quantScore: 80.0, sectorPct: 1.5, isDataExpired: false, isDataMissing: false, barsCount: 35
        )
        XCTAssertFalse(sb80BadEntry.canBuy)

        // 80 分但行情过期
        let sb80Expired = SafeBuyResearchEngine.assess(
            code: "600519", name: "贵州茅台", indicatorBar: ind, tradePlan: goodPlan,
            sectorRank: 2, rsDiffPct: 3.0, hasMajorRisk: false,
            quantScore: 80.0, sectorPct: 1.5, isDataExpired: true, isDataMissing: false, barsCount: 35
        )
        XCTAssertFalse(sb80Expired.canBuy)

        // 80 分但关键数据缺失（K线<25）
        let sb80Missing = SafeBuyResearchEngine.assess(
            code: "600519", name: "贵州茅台", indicatorBar: ind, tradePlan: goodPlan,
            sectorRank: 2, rsDiffPct: 3.0, hasMajorRisk: false,
            quantScore: 80.0, sectorPct: 1.5, isDataExpired: false, isDataMissing: true, barsCount: 15
        )
        XCTAssertFalse(sb80Missing.canBuy)
    }

    // 交易计划计算与 100 股整手/2%风控验证
    func testTradePlanSizingAndFeeMath() {
        let bars = makeUptrendBars(count: 35, endClose: 20.0)
        let ind = TechnicalIndicators.compute(bars: bars).last!
        let plan = TradePlanner.buildPlan(indicatorBar: ind, totalEquity: 100_000, availCash: 100_000)
        XCTAssertLessThan(plan.stopLoss, plan.entryLow)
        XCTAssertLessThanOrEqual(plan.entryLow, plan.entryHigh)
        XCTAssertLessThan(plan.entryHigh, plan.takeProfit)
        XCTAssertEqual(plan.suggestedQty % 100, 0)
        XCTAssertGreaterThan(plan.suggestedQty, 0)
        XCTAssertGreaterThan(plan.estimatedBuyFee, 0)
        XCTAssertGreaterThanOrEqual(plan.rewardRisk, 2.0)
    }
}
