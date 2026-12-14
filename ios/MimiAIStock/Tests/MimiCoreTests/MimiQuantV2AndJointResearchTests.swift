import XCTest
@testable import MimiCore

private final class V2MockKeychain: KeychainStoring {
    var store: [String: String] = [:]
    func save(key: String, value: String) -> Bool { store[key] = value; return true }
    func load(key: String) -> String? { store[key] }
    func delete(key: String) -> Bool { store.removeValue(forKey: key); return true }
}

private final class V2MockTransport: DeepSeekHTTPTransport {
    var callCount = 0
    var handler: ((URL, Data) -> (Data, Int))?
    func postJSON(url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> (Data, Int) {
        callCount += 1
        return handler?(url, body) ?? (Data("{}".utf8), 500)
    }
    func getJSON(url: URL, headers: [String: String], timeout: TimeInterval) async throws -> (Data, Int) {
        return (Data("{\"data\":[{\"id\":\"deepseek-v4-pro\"}]}".utf8), 200)
    }
}

final class MimiQuantV2AndJointResearchTests: XCTestCase {

    private func makeBars(count: Int = 65, breakoutLast: Bool = true) -> [DailyBar] {
        var bars: [DailyBar] = []
        var price = 10.0
        for i in 0..<(count - 1) {
            price += (i % 3 == 0 ? 0.04 : -0.01)
            bars.append(DailyBar(
                date: String(format: "2026-10-%02d", (i % 28) + 1),
                open: price * 0.995, high: price * 1.01, low: price * 0.99, close: price,
                volume: 1_000_000, amount: 1.2e8, turnover: 3.0, pctChg: 0.3
            ))
        }
        let lastClose = breakoutLast ? price * 1.045 : price * 0.995
        bars.append(DailyBar(
            date: "2026-12-14",
            open: price, high: lastClose * 1.005, low: price * 0.995, close: lastClose,
            volume: 2_800_000, amount: 3.8e8, turnover: 5.5, pctChg: breakoutLast ? 4.5 : -0.5
        ))
        return bars
    }

    func testSixStrategiesAndExperimentalScorerAndSafeBuy() throws {
        let db = try MimiDatabase(path: ":memory:")
        let bars = makeBars(count: 65, breakoutLast: true)
        let ind = TechnicalIndicators.compute(bars: bars).last!

        let hits = SixStrategyEngine.evaluate(indicatorBar: ind, sectorRank: 2, sectorPct: 1.5, hasActiveFlowData: false)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.contains { $0.strategyName == CoreStrategyKind.volumeBreakout.rawValue })
        XCTAssertTrue(hits.contains { $0.strategyName == CoreStrategyKind.sectorLeader.rawValue })
        XCTAssertTrue(hits.contains { $0.strategyName == CoreStrategyKind.capitalAnomaly.rawValue })
        let capHit = hits.first { $0.strategyName == CoreStrategyKind.capitalAnomaly.rawValue }!
        XCTAssertTrue(capHit.reason.contains("主动资金明细缺失"))

        let saved = SixStrategyEngine.saveSignals(
            db: db, tradeDate: "2026-12-14",
            items: [("600519", "贵州茅台", ind.bar.close, ind.bar.close * 0.94, ind.bar.close * 1.12, hits)],
            marketRegime: "强势市场"
        )
        XCTAssertEqual(saved, hits.count)
        let stats = SixStrategyEngine.performanceStats(db: db)
        XCTAssertEqual(stats.count, 6)

        // Experimental scorer: risk strictly deducts points
        let exp = ExperimentalScorerV2.score(indicatorBar: ind, sectorRank: 2, rs20d: 6.0)
        XCTAssertGreaterThan(exp.expScore, 0.0)

        // SafeBuy 7 checks & major risk pause
        let plan = TradePlanner.buildPlan(indicatorBar: ind)
        let sbSafe = SafeBuyResearchEngine.assess(code: "600519", name: "贵州茅台", indicatorBar: ind, tradePlan: plan, sectorRank: 2, rsDiffPct: 4.0)
        XCTAssertEqual(sbSafe.checks.count, 7)
        XCTAssertTrue(["S", "A", "B", "C"].contains(sbSafe.rating))

        let sbRisk = SafeBuyResearchEngine.assess(code: "600519", name: "贵州茅台", indicatorBar: ind, tradePlan: plan, sectorRank: 2, rsDiffPct: 4.0, hasMajorRisk: true, majorRiskNote: "退市风险警示")
        XCTAssertFalse(sbRisk.canBuy)
        XCTAssertEqual(sbRisk.rating, "C")
        SafeBuyResearchEngine.saveAssessments(db: db, tradeDate: "2026-12-14", list: [sbSafe, sbRisk])
    }

    func testPotentialPoolAndFiveLayerFunnelAndMarketEnvV2() throws {
        let db = try MimiDatabase(path: ":memory:")
        let bars = makeBars(count: 65, breakoutLast: false)
        let ind = TechnicalIndicators.compute(bars: bars).last!
        let pot = PotentialPoolEngine.evaluate(indicatorBar: ind, code: "000001", name: "平安银行", sectorRank: 4, rs20d: 3.0)
        if let pot {
            XCTAssertEqual(pot.note, "潜力观察不等于买入信号")
            XCTAssertTrue([PotentialStage.latentWatch, .waitConfirm, .breakoutConfirmed, .chasingRisk, .invalidated].contains(pot.stage))
            PotentialPoolEngine.savePool(db: db, tradeDate: "2026-12-14", items: [pot])
        }

        let env = MarketEnvironmentV2Analyzer.evaluate(
            indices: [IndexQuote(code: "000001", name: "上证指数", price: 3400, pctChg: 1.2, change: 40, amount: 5.5e11)],
            hotSectors: [],
            spotQuotes: []
        )
        XCTAssertNil(env.upCount)
        XCTAssertTrue(env.sentimentNote.contains("严禁编造"))
        XCTAssertTrue(["强势市场", "震荡市场", "弱势市场", "高风险市场"].contains(env.regimeLabel))
    }

    func testDefaultAIConfigAndJointResearchModes() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = V2MockKeychain()
        let tr = V2MockTransport()
        let mgr = AIProviderManager(db: db, keychain: kc, transport: tr)

        // Default config: DeepSeek Pro enabled, GPT & Gemini disabled
        let defCfg = mgr.loadConfig()
        XCTAssertTrue(defCfg.isEnabled(.deepseek))
        XCTAssertFalse(defCfg.isEnabled(.openai))
        XCTAssertFalse(defCfg.isEnabled(.gemini))
        XCTAssertEqual(defCfg.modelId(for: .deepseek), "deepseek-v4-pro")

        let ctx = JointResearchStockContext(
            code: "600519", name: "贵州茅台", tradeDate: "2026-12-14",
            price: 1500.0, pctChg: 2.5, amount: 4.2e9, sector: "白酒",
            quantScore: 84.0, quantConclusion: "正式精选候选",
            marketEnv: "强势市场", maStructure: "多头排列",
            volRatio: "1.6", turnover: "1.2%", relativeStrength: "+4.2%",
            entryLow: 1480, entryHigh: 1510, pullbackPrice: 1485, breakoutPrice: 1515,
            stopLoss: 1430, takeProfit1: 1620, takeProfit2: 1710, rewardRisk: 2.1,
            suggestedQty: 100, invalidCondition: "跌破1430",
            dataSource: "东方财富", dataTimestamp: "2026-12-14 14:55:00"
        )

        let orch = JointResearchOrchestrator(db: db, aiManager: mgr)

        // Mode 0: all disabled -> 0 API calls
        mgr.setProviderEnabled(.deepseek, enabled: false)
        let rep0 = await orch.researchStock(context: ctx, forceRefresh: true)
        XCTAssertFalse(rep0.aiEnabled)
        XCTAssertEqual(rep0.researchMode, "未启用AI模型（纯量化）")
        XCTAssertEqual(tr.callCount, 0)

        // Mode 1: DeepSeek Pro only -> complete 15-task single model research
        _ = mgr.saveAPIKey("sk-ds-test", for: .deepseek)
        mgr.setProviderEnabled(.deepseek, enabled: true)
        tr.handler = { _, _ in
            let json = #"{"model":"deepseek-v4-pro","choices":[{"message":{"content":"{\"final_verdict\":\"建议等待回踩确认\",\"worth_buying_now\":false,\"major_risk_found\":false,\"bull_logic\":[\"量价配合\"],\"bear_logic\":[\"短线乖离\"]}"}}],"usage":{"prompt_tokens":120,"completion_tokens":80,"total_tokens":200}}"#
            return (Data(json.utf8), 200)
        }
        let rep1 = await orch.researchStock(context: ctx, forceRefresh: true)
        XCTAssertTrue(rep1.aiEnabled)
        XCTAssertTrue(rep1.researchMode.contains("单模型完整研究"))
        XCTAssertEqual(tr.callCount, 3) // Round1 + Round2 self-bear-review + Round3 final

        // Mode 3: All 3 enabled + major risk veto
        _ = mgr.saveAPIKey("sk-oai-test", for: .openai)
        _ = mgr.saveAPIKey("AIza-gem-test", for: .gemini)
        mgr.setProviderEnabled(.openai, enabled: true)
        mgr.setProviderEnabled(.gemini, enabled: true)
        tr.handler = { url, _ in
            if url.host == "generativelanguage.googleapis.com" {
                let gJson = #"{"candidates":[{"content":{"parts":[{"text":"{\"final_verdict\":\"买入\",\"major_risk_found\":true,\"worth_buying_now\":true}"}]}}],"usageMetadata":{"promptTokenCount":50,"candidatesTokenCount":30,"totalTokenCount":80}}"#
                return (Data(gJson.utf8), 200)
            }
            let oJson = #"{"model":"gpt-4o-mini","choices":[{"message":{"content":"{\"final_verdict\":\"建议买入\",\"worth_buying_now\":true,\"major_risk_found\":false}"}}],"usage":{"prompt_tokens":100,"completion_tokens":60,"total_tokens":160}}"#
            return (Data(oJson.utf8), 200)
        }
        let rep3 = await orch.researchStock(context: ctx, forceRefresh: true)
        XCTAssertEqual(rep3.researchMode, "三模型联合独立研究（GPT裁决）")
        XCTAssertEqual(rep3.judgeModel, "openai")
        XCTAssertFalse(rep3.item17WorthBuyingNow) // Vetoed by major_risk_found == true!
        XCTAssertTrue(rep3.finalVerdict.contains("暂停买入"))

        // Cache hit verification
        let beforeCalls = tr.callCount
        let repCached = await orch.researchStock(context: ctx, forceRefresh: false)
        XCTAssertTrue(repCached.fromCache)
        XCTAssertEqual(tr.callCount, beforeCalls)
    }
}
