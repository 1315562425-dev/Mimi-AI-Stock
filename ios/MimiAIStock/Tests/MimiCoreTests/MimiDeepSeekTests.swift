import XCTest
@testable import MimiCore

private final class MockKeychainStore: KeychainStoring {
    private var storage: [String: String] = [:]

    func save(key: String, value: String) -> Bool {
        storage[key] = value
        return true
    }

    func load(key: String) -> String? {
        storage[key]
    }

    func delete(key: String) -> Bool {
        storage.removeValue(forKey: key)
        return true
    }
}

private final class MockDeepSeekTransport: DeepSeekHTTPTransport {
    var callCount = 0
    var handler: ((URL, [String: String], Data) async throws -> (Data, Int))?

    func postJSON(url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> (Data, Int) {
        callCount += 1
        if let handler {
            return try await handler(url, headers, body)
        }
        return (Data(), 500)
    }
}

final class MimiDeepSeekTests: XCTestCase {

    private func makeSampleWatchlistItem(code: String = "002708", score: Double = 85.0) -> WatchlistItem {
        let eval = AutopilotEngine.evaluatePreBuyState(
            refClose: 21.50, currentPrice: 21.50, prevClose: 20.50,
            code: code, name: "光洋股份",
            entryLow: 21.00, entryHigh: 21.80,
            stopLoss: 20.10, takeProfit: 23.60,
            marketAllow: true, dataUsable: true, dataStatus: "实时",
            reasons: "均线多头+放量突破"
        )
        return WatchlistItem(code: code, name: "光洋股份", score: score, price: 21.50, evaluation: eval, reasons: "均线多头+放量突破")
    }

    func testKeychainSaveLoadDeleteAndNoDBLeak() throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockKeychainStore()
        let ds = DeepSeekService(db: db, keychain: kc, transport: MockDeepSeekTransport())

        XCTAssertFalse(ds.hasAPIKey())
        XCTAssertEqual(ds.maskedAPIKey(), "未配置")

        let secret = "sk-test-secret-key-12345678"
        XCTAssertTrue(ds.saveAPIKey(secret))
        XCTAssertTrue(ds.hasAPIKey())
        XCTAssertEqual(ds.loadAPIKey(), secret)
        XCTAssertEqual(ds.maskedAPIKey(), "sk-t••••5678")

        // 确认密钥未进入 SQLite kv 表
        let kvRows = try db.query("SELECT key, value FROM kv")
        for r in kvRows {
            let v = r["value"] as? String ?? ""
            XCTAssertFalse(v.contains(secret), "API Key 严禁写入 SQLite")
        }

        XCTAssertTrue(ds.deleteAPIKey())
        XCTAssertFalse(ds.hasAPIKey())
        XCTAssertNil(ds.loadAPIKey())
    }

    func testValidJSONResponseCachingAndBudgetControl() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockKeychainStore()
        let transport = MockDeepSeekTransport()
        let ds = DeepSeekService(db: db, keychain: kc, transport: transport)
        _ = ds.saveAPIKey("sk-valid-key-9999")

        transport.handler = { url, headers, _ in
            XCTAssertEqual(url.absoluteString, DeepSeekService.officialEndpoint)
            XCTAssertEqual(headers["Authorization"], "Bearer sk-valid-key-9999")
            let inner = """
            {"decision":"买入","alignment":"一致","reasons":["放量突破前高","板块热度靠前"],"main_risk":"短线获利盘兑现","wait_condition":"回踩21.2元不破","summary":"量价配合良好，可按计划执行"}
            """
            let resp: [String: Any] = [
                "choices": [["message": ["content": inner]]],
                "usage": ["prompt_tokens": 300, "completion_tokens": 120, "prompt_cache_hit_tokens": 100]
            ]
            return (try JSONSerialization.data(withJSONObject: resp), 200)
        }

        let item = makeSampleWatchlistItem()
        let first = await ds.analyzeCandidate(item, tradeDate: "2026-12-13", marketAdvice: "适合操作")
        XCTAssertEqual(first.origin, .deepseekLive)
        XCTAssertEqual(first.decision, "买入")
        XCTAssertEqual(first.alignment, "一致")
        XCTAssertEqual(transport.callCount, 1)

        // 第二次同日同股命中缓存，不再发 HTTP 请求
        let second = await ds.analyzeCandidate(item, tradeDate: "2026-12-13", marketAdvice: "适合操作")
        XCTAssertEqual(second.origin, .deepseekCached)
        XCTAssertEqual(transport.callCount, 1)

        // 验证每日用量统计
        let usage = ds.loadTodayUsage()
        XCTAssertEqual(usage.calls, 1)
        XCTAssertEqual(usage.totalTokens, 420)
        XCTAssertGreaterThan(usage.estimatedCostUSD, 0.0)
    }

    func testErrorHandling401_402_429_TimeoutAndBadJSON() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockKeychainStore()
        let transport = MockDeepSeekTransport()
        let ds = DeepSeekService(db: db, keychain: kc, transport: transport)
        _ = ds.saveAPIKey("sk-bad-key")

        let item = makeSampleWatchlistItem(code: "600519")

        // 1. 401 无效 Key
        transport.handler = { _, _, _ in (Data(), 401) }
        let r401 = await ds.analyzeCandidate(item, tradeDate: "2026-12-13", marketAdvice: "震荡", forceRefresh: true)
        XCTAssertEqual(r401.origin, .localRule)
        XCTAssertTrue(r401.errorMessage.contains("401"))

        // 2. 402 余额不足
        transport.handler = { _, _, _ in (Data(), 402) }
        let r402 = await ds.analyzeCandidate(item, tradeDate: "2026-12-13", marketAdvice: "震荡", forceRefresh: true)
        XCTAssertEqual(r402.origin, .localRule)
        XCTAssertTrue(r402.errorMessage.contains("余额不足"))

        // 3. 429 限流
        transport.handler = { _, _, _ in (Data(), 429) }
        let r429 = await ds.analyzeCandidate(item, tradeDate: "2026-12-13", marketAdvice: "震荡", forceRefresh: true)
        XCTAssertEqual(r429.origin, .localRule)
        XCTAssertTrue(r429.errorMessage.contains("429"))

        // 4. 超时
        transport.handler = { _, _, _ in throw DeepSeekError.networkError("请求超时") }
        let rTimeout = await ds.analyzeCandidate(item, tradeDate: "2026-12-13", marketAdvice: "震荡", forceRefresh: true)
        XCTAssertEqual(rTimeout.origin, .localRule)
        XCTAssertTrue(rTimeout.errorMessage.contains("超时"))

        // 5. 空白/非 JSON 响应降级
        transport.handler = { _, _, _ in
            let resp: [String: Any] = ["choices": [["message": ["content": "   "]]]]
            return (try JSONSerialization.data(withJSONObject: resp), 200)
        }
        let rBadJSON = await ds.analyzeCandidate(item, tradeDate: "2026-12-13", marketAdvice: "震荡", forceRefresh: true)
        XCTAssertEqual(rBadJSON.origin, .localRule)
        XCTAssertTrue(rBadJSON.errorMessage.contains("JSON"))
    }

    func testDailyCallLimitBlocksExtraCalls() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockKeychainStore()
        let transport = MockDeepSeekTransport()
        let ds = DeepSeekService(db: db, keychain: kc, transport: transport)
        _ = ds.saveAPIKey("sk-limit-test")

        var cfg = DeepSeekBudgetConfig()
        cfg.dailyCallLimit = 1
        ds.saveConfig(cfg)

        transport.handler = { _, _, _ in
            let resp: [String: Any] = [
                "choices": [["message": ["content": "{\"decision\":\"观望\",\"alignment\":\"分歧\",\"reasons\":[],\"main_risk\":\"高\",\"wait_condition\":\"等\",\"summary\":\"谨慎\"}"]]],
                "usage": ["prompt_tokens": 100, "completion_tokens": 50, "prompt_cache_hit_tokens": 0]
            ]
            return (try JSONSerialization.data(withJSONObject: resp), 200)
        }

        let item1 = makeSampleWatchlistItem(code: "000001")
        let item2 = makeSampleWatchlistItem(code: "000002")

        let res1 = await ds.analyzeCandidate(item1, tradeDate: "2026-12-13", marketAdvice: "震荡")
        XCTAssertEqual(res1.origin, .deepseekLive)

        let res2 = await ds.analyzeCandidate(item2, tradeDate: "2026-12-13", marketAdvice: "震荡")
        XCTAssertEqual(res2.origin, .localRule)
        XCTAssertTrue(res2.errorMessage.contains("上限"))
        XCTAssertEqual(transport.callCount, 1)
    }

    func testHoldingPrivacyPreviewDoesNotLeakSecrets() {
        let h = UserHoldingRecord(
            id: 1, code: "002708", name: "光洋股份", buyPrice: 21.48, qty: 1400, buyDate: "2026-12-10",
            costPrice: 21.48, fees: 0.0, stopLoss: 20.40, takeProfit1: 22.98, takeProfit2: 24.48,
            status: "open", notes: ""
        )
        let diag = PositionAdvisorService.diagnose(holding: h, currentPrice: 21.80, currentDate: "2026-12-13")
        let preview = DeepSeekService.buildHoldingPromptPreview(holding: h, currentPrice: 21.80, diag: diag)
        XCTAssertTrue(preview.contains("002708"))
        XCTAssertTrue(preview.contains("脱敏"))
        XCTAssertFalse(preview.contains("sk-"))
    }

    func testConcurrentCallsRespectDailyLimit() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockKeychainStore()
        let transport = MockDeepSeekTransport()
        let ds = DeepSeekService(db: db, keychain: kc, transport: transport)
        _ = ds.saveAPIKey("sk-concurrent-test")

        var cfg = DeepSeekBudgetConfig()
        cfg.dailyCallLimit = 2
        ds.saveConfig(cfg)

        transport.handler = { _, _, _ in
            try? await Task.sleep(nanoseconds: 50_000_000)
            let resp: [String: Any] = [
                "choices": [["message": ["content": "{\"decision\":\"买入\",\"alignment\":\"一致\",\"reasons\":[\"强\"],\"main_risk\":\"波动\",\"wait_condition\":\"回踩\",\"summary\":\"可行\"}"]]],
                "usage": ["prompt_tokens": 100, "completion_tokens": 50, "prompt_cache_hit_tokens": 0, "total_tokens": 150]
            ]
            return (try JSONSerialization.data(withJSONObject: resp), 200)
        }

        let items = (1...4).map { makeSampleWatchlistItem(code: String(format: "00000%d", $0)) }
        let results = await withTaskGroup(of: DeepSeekStockAnalysis.self) { group in
            for it in items {
                group.addTask {
                    await ds.analyzeCandidate(it, tradeDate: "2026-12-13", marketAdvice: "适合操作")
                }
            }
            var arr: [DeepSeekStockAnalysis] = []
            for await r in group { arr.append(r) }
            return arr
        }

        let liveCount = results.filter { $0.origin == .deepseekLive }.count
        let fallbackCount = results.filter { $0.origin == .localRule }.count
        XCTAssertEqual(liveCount, 2, "并发调用也必须严格受限于每日 2 次上限")
        XCTAssertEqual(fallbackCount, 2)
        XCTAssertEqual(transport.callCount, 2)
    }

    func testScoringDiagnosticsSummaryWhenNoFormalPicks() {
        let scores: [Double] = [78.0, 74.0, 68.0, 62.0, 55.0, 50.0]
        let candidates: [SelectedCandidate] = scores.enumerated().map { idx, sc in
            let detail = StockScoreDetail(
                score: sc,
                hasSignal: false,
                reasons: [],
                riskHints: ["量能一般"],
                noBuyReason: "未达80分精选门槛",
                subScores: SubScores(trend: 15, volAmt: 12, sector: 14, fundFlow: 6, pattern: 8, riskDeduct: 2),
                scoreDisclaimer: ""
            )
            let plan = TradePlan(
                refClose: 10.2, atr14: 0.4, entryLow: 10.0, entryHigh: 10.5,
                breakoutPrice: 10.35, pullbackPrice: 10.0, stopLoss: 9.5, takeProfit: 11.5,
                stopPct: 5.0, rewardRisk: 2.0, invalidCondition: "跌破9.50",
                suggestedQty: 100, estimatedBuyFee: 5.0, maxPlannedLoss: 50.0
            )
            return SelectedCandidate(
                rank: idx + 1,
                code: String(format: "00000%d", idx + 1),
                name: "测试股\(idx + 1)",
                sector: idx == 0 ? "" : "半导体",
                tradeDate: "2026-12-13",
                close: 10.2,
                pctChg: 3.1,
                amount: 2e8,
                scoreDetail: detail,
                tradePlan: plan
            )
        }

        let diag = ScoringDiagnosticsSummary.build(
            scannedCount: 5000,
            stage1Count: 60,
            validDataCount: 55,
            failedDataCount: 5,
            candidates: candidates,
            formalPickCount: 0,
            hasSectorData: true,
            hasIndustryMap: true
        )

        XCTAssertEqual(diag.scannedCount, 5000)
        XCTAssertEqual(diag.validDataCount, 55)
        XCTAssertEqual(diag.failedDataCount, 5)
        XCTAssertEqual(diag.maxScore, 78.0)
        XCTAssertEqual(diag.distribution.ge80, 0)
        XCTAssertEqual(diag.distribution.s75to79, 1)
        XCTAssertEqual(diag.distribution.s70to74, 1)
        XCTAssertEqual(diag.distribution.s60to69, 2)
        XCTAssertEqual(diag.distribution.lt60, 2)
        XCTAssertEqual(diag.top5WatchStocks.count, 5)
        XCTAssertEqual(diag.top5WatchStocks[0].score, 78.0)
        XCTAssertTrue(diag.top5WatchStocks[0].dataMissingStatus.contains("行业映射缺失"))
        XCTAssertTrue(diag.emptyReason.contains("80 分"))
    }
}
