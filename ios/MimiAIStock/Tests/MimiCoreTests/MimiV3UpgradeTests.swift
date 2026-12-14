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

    // 13: 独立自选股中心（多分类、移出不误删持仓/交易）
    func testWatchlistCenterMultiCategoryAndSafeRemoval() throws {
        let db = try MimiDatabase(path: ":memory:")
        let ledger = TradeLedgerService(db: db)
        _ = try ledger.addTrade(accountType: .paper, code: "600519", name: "贵州茅台", side: .buy, tradeDate: "2026-12-10", tradeTime: "10:00:00", price: 100.0, qty: 100)

        let wl = WatchlistCenterService(db: db)
        wl.addStock(code: "600519", name: "贵州茅台", source: "首页", categories: [.shortTerm, .holdingWatch], quantScore: 82.0)
        XCTAssertEqual(wl.listAll().count, 1)
        XCTAssertEqual(wl.listAll()[0].categories.count, 2)

        wl.removeStock(code: "600519")
        XCTAssertEqual(wl.listAll().count, 0)
        // 确认未误删交易账本中的持仓记录
        let outcome = ledger.replayAccount(accountType: .paper, quotes: [:], asOfDate: "2026-12-14")
        XCTAssertEqual(outcome.positions.count, 1)
    }

    // 14: 8类刷新防重与状态记录
    func testRefreshManagerDeduplication() {
        let mgr = RefreshManagerService()
        XCTAssertTrue(mgr.markStarted(.quotes))
        XCTAssertFalse(mgr.markStarted(.quotes)) // 重复并发被拦截
        XCTAssertFalse(mgr.canStart(.all))      // 子任务进行中时不允许并发全部刷新
        mgr.markFinished(.quotes, ok: true, successCount: 3, failCount: 0, dataSource: "eastmoney", usedCache: false, isExpired: false)
        XCTAssertTrue(mgr.canStart(.all))
    }

    // 7: DeepSeek 默认 Pro 且禁止静默降级
    func testDeepSeekDefaultProConfig() {
        let cfg = DeepSeekBudgetConfig()
        XCTAssertEqual(cfg.model, DeepSeekModelOption.pro.rawValue)
        XCTAssertFalse(cfg.autoAnalyzeFormalPicks)
    }
}
