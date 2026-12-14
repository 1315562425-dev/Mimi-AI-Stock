import XCTest
@testable import MimiCore

private final class MockMultiKeychain: KeychainStoring {
    var store: [String: String] = [:]
    func save(key: String, value: String) -> Bool { store[key] = value; return true }
    func load(key: String) -> String? { store[key] }
    func delete(key: String) -> Bool { store.removeValue(forKey: key); return true }
}

private final class MockMultiTransport: DeepSeekHTTPTransport {
    var handler: ((URL, [String: String], Data) throws -> (Data, Int))?
    var getHandler: ((URL, [String: String]) throws -> (Data, Int))?
    var callHosts: [String] = []

    func postJSON(url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> (Data, Int) {
        callHosts.append(url.host ?? "")
        guard let handler else {
            throw DeepSeekError.networkError("mock unconfigured")
        }
        return try handler(url, headers, body)
    }

    func getJSON(url: URL, headers: [String: String], timeout: TimeInterval) async throws -> (Data, Int) {
        callHosts.append(url.host ?? "")
        guard let getHandler else {
            throw DeepSeekError.networkError("mock get unconfigured")
        }
        return try getHandler(url, headers)
    }
}

final class MimiMultiAIProviderTests: XCTestCase {

    func testThreeProvidersConnectionAndKeychainLifecycle() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockMultiKeychain()
        let tr = MockMultiTransport()
        let mgr = AIProviderManager(db: db, keychain: kc, transport: tr)

        XCTAssertTrue(mgr.saveAPIKey("sk-openai-secret-1234", for: .openai))
        XCTAssertTrue(mgr.saveAPIKey("AIza-gemini-secret-5678", for: .gemini))
        XCTAssertTrue(mgr.saveAPIKey("sk-deepseek-secret-9012", for: .deepseek))

        XCTAssertTrue(mgr.hasAPIKey(for: .openai))
        XCTAssertTrue(mgr.hasAPIKey(for: .gemini))
        XCTAssertTrue(mgr.hasAPIKey(for: .deepseek))
        XCTAssertEqual(mgr.maskedAPIKey(for: .openai), "sk-o****1234")

        tr.handler = { url, headers, _ in
            if url.host == "generativelanguage.googleapis.com" {
                XCTAssertEqual(headers["x-goog-api-key"], "AIza-gemini-secret-5678")
                let json = #"{"candidates":[{"content":{"parts":[{"text":"{\"ok\":true}"}]}}],"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":5,"totalTokenCount":15}}"#
                return (Data(json.utf8), 200)
            } else {
                let json = #"{"choices":[{"message":{"content":"{\"ok\":true}"}}],"usage":{"prompt_tokens":12,"completion_tokens":6,"total_tokens":18}}"#
                return (Data(json.utf8), 200)
            }
        }

        let r1 = await mgr.testConnection(for: .openai)
        let r2 = await mgr.testConnection(for: .gemini)
        let r3 = await mgr.testConnection(for: .deepseek)
        XCTAssertTrue(r1.ok)
        XCTAssertTrue(r2.ok)
        XCTAssertTrue(r3.ok)

        // Delete key
        XCTAssertTrue(mgr.deleteAPIKey(for: .openai))
        XCTAssertFalse(mgr.hasAPIKey(for: .openai))
        let rFail = await mgr.testConnection(for: .openai)
        XCTAssertFalse(rFail.ok)
    }

    func testAutoFailoverFromOpenAIToGeminiToDeepSeekAndTokenAccounting() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockMultiKeychain()
        let tr = MockMultiTransport()
        let mgr = AIProviderManager(db: db, keychain: kc, transport: tr)

        _ = mgr.saveAPIKey("sk-openai-1111", for: .openai)
        _ = mgr.saveAPIKey("AIza-gemini-2222", for: .gemini)
        _ = mgr.saveAPIKey("sk-deepseek-3333", for: .deepseek)

        var cfg = MultiAIConfig()
        cfg.enabledProviders[AIModelKind.openai.rawValue] = true
        cfg.enabledProviders[AIModelKind.gemini.rawValue] = true
        cfg.enabledProviders[AIModelKind.deepseek.rawValue] = true
        cfg.primary = .openai
        cfg.fallbackOrder = [.gemini, .deepseek]
        cfg.autoFailover = true
        mgr.saveConfig(cfg)

        tr.handler = { url, _, _ in
            if url.host == "api.openai.com" {
                return (Data(), 503) // server error -> eligible for failover
            }
            if url.host == "generativelanguage.googleapis.com" {
                return (Data(), 429) // rate limit -> eligible for failover
            }
            let json = #"{"choices":[{"message":{"content":"{\"result\":\"ok\"}"}}],"usage":{"prompt_tokens":100,"completion_tokens":50,"total_tokens":150}}"#
            return (Data(json.utf8), 200)
        }

        let res = try await mgr.generateJSON(systemPrompt: "sys", userPrompt: "usr", cacheKey: "test_fo")
        XCTAssertEqual(res.usedProvider, .deepseek)
        XCTAssertTrue(res.didFailover)
        XCTAssertTrue(res.failoverNotice.contains("DeepSeek"))
        XCTAssertEqual(res.totalTokens, 150)
        XCTAssertEqual(tr.callHosts, ["api.openai.com", "generativelanguage.googleapis.com", "api.deepseek.com"])

        // Token accounting
        let tot = mgr.totalUsageToday()
        XCTAssertEqual(tot.calls, 1)
        XCTAssertEqual(tot.tokens, 150)

        // Same-day cache hit does not make another network call
        let cached = try await mgr.generateJSON(systemPrompt: "sys", userPrompt: "usr", cacheKey: "test_fo")
        XCTAssertTrue(cached.fromCache)
        XCTAssertEqual(tr.callHosts.count, 3)
    }

    func testInvalidAPIKeyDoesNotSilentlyFailoverAndKeyNeverLeaks() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockMultiKeychain()
        let tr = MockMultiTransport()
        let mgr = AIProviderManager(db: db, keychain: kc, transport: tr)

        let secret = "sk-secret-do-not-leak-9999"
        _ = mgr.saveAPIKey(secret, for: .openai)
        _ = mgr.saveAPIKey("sk-deepseek-3333", for: .deepseek)

        var cfg = MultiAIConfig()
        cfg.enabledProviders[AIModelKind.openai.rawValue] = true
        cfg.enabledProviders[AIModelKind.deepseek.rawValue] = true
        cfg.primary = .openai
        cfg.fallbackOrder = [.deepseek]
        cfg.autoFailover = true
        mgr.saveConfig(cfg)

        tr.handler = { _, _, _ in
            return (Data("{\"error\":\"invalid \(secret)\"}".utf8), 401)
        }

        do {
            _ = try await mgr.generateJSON(systemPrompt: "sys", userPrompt: "usr")
            XCTFail("Expected invalidAPIKey error")
        } catch let err as AIProviderError {
            if case .invalidAPIKey(let kind, _) = err {
                XCTAssertEqual(kind, .openai)
            } else {
                XCTFail("Unexpected error: \(err)")
            }
        }
        // Only called OpenAI once, did not silently switch on invalid key
        XCTAssertEqual(tr.callHosts, ["api.openai.com"])

        // Verify secret is sanitized in stored status
        let st = mgr.providerStatus(for: .openai)
        XCTAssertFalse(st.lastError.contains(secret))
    }

    func testAutoAIDisabledFallsBackToLocalQuantInSingleStockAnalysis() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockMultiKeychain()
        let tr = MockMultiTransport()
        let ds = DeepSeekService(db: db, keychain: kc, transport: tr)

        _ = ds.providerManager.saveAPIKey("sk-deepseek-3333", for: .deepseek)
        var cfg = ds.providerManager.loadConfig()
        cfg.autoAIEnabled = false
        ds.providerManager.saveConfig(cfg)

        let sub = SubScores(trend: 22, volAmt: 16, sector: 16, fundFlow: 14, pattern: 13, riskDeduct: 0)
        let report = await ds.analyzeSingleStock(
            code: "600519", name: "贵州茅台", tradeDate: "2026-04-02",
            price: 1500, pctChg: 1.2, quantScore: 81, subScores: sub,
            entryLow: 1485, entryHigh: 1530, stopLoss: 1425, takeProfit1: 1620,
            conclusion: "值得买入", marketAdvice: "偏强", reasons: ["多头排列"], riskHints: []
        )
        XCTAssertEqual(report.origin, .localRule)
        XCTAssertTrue(report.errorMessage.contains("本地量化引擎"))
        XCTAssertEqual(tr.callHosts.count, 0)
    }

    func testDeepSeekOfficialModelCheckThinkingRoutingAndBudgetCap() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let kc = MockMultiKeychain()
        let tr = MockMultiTransport()
        let mgr = AIProviderManager(db: db, keychain: kc, transport: tr)
        _ = mgr.saveAPIKey("sk-ds-test-1234", for: .deepseek)

        // 1. Check /models returns only deepseek-flash (Pro offline)
        tr.getHandler = { _, _ in
            let json = #"{"data":[{"id":"deepseek-flash"}]}"#
            return (Data(json.utf8), 200)
        }
        let modelSt = await mgr.checkDeepSeekOfficialModels()
        XCTAssertTrue(modelSt.isFlashAvailable)
        XCTAssertFalse(modelSt.isProAvailable)

        // 2. User selects deepseek-v4-pro while /models says Pro offline -> MUST NOT auto-downgrade to Flash
        var cfg = mgr.loadConfig()
        cfg.primary = .deepseek
        cfg.modelIds[AIModelKind.deepseek.rawValue] = "deepseek-v4-pro"
        cfg.allowDeepThinking = true
        cfg.deepThinkingMaxTokens = 2000
        cfg.standardMaxTokens = 900
        mgr.saveConfig(cfg)

        do {
            _ = try await mgr.generateJSON(systemPrompt: "sys", userPrompt: "usr", complexity: .standardTop5)
            XCTFail("Pro不可用时禁止静默降级Flash，应显式报错")
        } catch let err as AIProviderError {
            XCTAssertTrue(err.localizedDescription.contains("禁止静默降级"))
        }

        // 3. When /models confirms deepseek-v4-pro is available, both Top5 & Complex use Pro
        tr.getHandler = { _, _ in
            let json = #"{"data":[{"id":"deepseek-flash"},{"id":"deepseek-v4-pro"}]}"#
            return (Data(json.utf8), 200)
        }
        let proSt = await mgr.checkDeepSeekOfficialModels()
        XCTAssertTrue(proSt.isProAvailable)

        var lastPayload: [String: Any] = [:]
        tr.handler = { _, _, body in
            lastPayload = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let json = #"{"model":"deepseek-v4-pro","choices":[{"message":{"content":"{\"ok\":true}"}}],"usage":{"prompt_tokens":100,"completion_tokens":80,"completion_tokens_details":{"reasoning_tokens":30},"total_tokens":180}}"#
            return (Data(json.utf8), 200)
        }

        let rTop5 = try await mgr.generateJSON(
            systemPrompt: "sys", userPrompt: "usr",
            complexity: .standardTop5, allowDeepThinking: false
        )
        XCTAssertEqual(rTop5.usedModelId, "deepseek-v4-pro")
        XCTAssertEqual(rTop5.thinkingMode, .standard)
        XCTAssertFalse(rTop5.wasRoutedToFlash)
        XCTAssertEqual(lastPayload["max_tokens"] as? Int, 900)
        XCTAssertNil(lastPayload["reasoning_effort"])

        let rComplex = try await mgr.generateJSON(
            systemPrompt: "sys", userPrompt: "usr",
            complexity: .complexSingleStock, allowDeepThinking: true
        )
        XCTAssertEqual(rComplex.usedModelId, "deepseek-v4-pro")
        XCTAssertEqual(rComplex.thinkingMode, .deepThinking)
        XCTAssertEqual(rComplex.reasoningTokens, 30)
        XCTAssertGreaterThan(rComplex.estimatedCostUSD, 0.0)
        XCTAssertEqual(lastPayload["max_tokens"] as? Int, 2000)
        XCTAssertEqual(lastPayload["reasoning_effort"] as? String, "medium")

        // Deprecated deepseek-chat is mapped to deepseek-v4-pro
        cfg.modelIds[AIModelKind.deepseek.rawValue] = "deepseek-chat"
        mgr.saveConfig(cfg)
        let rDep = try await mgr.generateJSON(systemPrompt: "sys", userPrompt: "usr")
        XCTAssertEqual(rDep.requestedModelId, "deepseek-v4-pro")
    }
}
