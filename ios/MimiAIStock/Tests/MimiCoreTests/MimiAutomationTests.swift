import XCTest
@testable import MimiCore

private final class MockNetworkMonitor: NetworkReachabilityMonitoring {
    var isConnected: Bool = true
    var onStatusChange: ((Bool) -> Void)?
    func start() {}
    func stop() {}
    func simulate(online: Bool) {
        isConnected = online
        onStatusChange?(online)
    }
}

private final class MockURLProtocol: URLProtocol {
    static var requestCount: Int = 0
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.withLock { Self.requestCount += 1 }
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: "Mock", code: -1))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class MimiAutomationTests: XCTestCase {

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    func testDeduplicationAndRateLimitFallbackRecovery() async throws {
        MockURLProtocol.lock.withLock { MockURLProtocol.requestCount = 0 }
        var failEastmoney = true

        MockURLProtocol.handler = { req in
            let urlStr = req.url?.absoluteString ?? ""
            if urlStr.contains("eastmoney") && failEastmoney {
                let resp = HTTPURLResponse(url: req.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!
                return (resp, Data())
            }
            if urlStr.contains("sinajs") {
                let text = #"var hq_str_s_sh000001="上证指数,3630.00,1.00,0.03,1000,10000";"#
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, text.data(using: .utf8)!)
            }
            let json = #"{"data":{"diff":[{"f2":3635.0,"f3":0.15,"f4":5.0,"f6":1e11,"f12":"000001","f14":"上证指数","f18":3630.0}]}}"#
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, json.data(using: .utf8)!)
        }

        let db = try MimiDatabase(path: ":memory:")
        let provider = MarketDataProvider(db: db, session: makeMockSession())
        let repo = MarketRepository(db: db, provider: provider)

        // 1. 并发请求去重：同时发起 3 次 indexSpot(ttl: 20)，东财 429 熔断后自动切新浪
        async let r1 = repo.indexSpot(ttl: 20)
        async let r2 = repo.indexSpot(ttl: 20)
        async let r3 = repo.indexSpot(ttl: 20)
        let results = await [r1, r2, r3]

        XCTAssertTrue(results.allSatisfy { $0.ok && $0.source == "sina" })
        XCTAssertTrue(provider.isBlocked(sourceKey: "em_ulist"), "东财 429 后应进入熔断冷却")
        let countAfterFirst = MockURLProtocol.lock.withLock { MockURLProtocol.requestCount }
        XCTAssertEqual(countAfterFirst, 2, "并发去重应只触发 1 次东财(429) + 1 次新浪(200)")

        // 2. TTL 有效期内再次请求，不应重复访问网络
        let r4 = await repo.indexSpot(ttl: 20)
        XCTAssertTrue(r4.ok)
        let countAfterTTL = MockURLProtocol.lock.withLock { MockURLProtocol.requestCount }
        XCTAssertEqual(countAfterTTL, 2, "TTL 有效期内不应重复请求网络")

        // 3. 冷却过期且东财恢复后，重新尝试主数据源东财成功
        failEastmoney = false
        provider.markBlocked(sourceKey: "em_ulist", seconds: -1)
        let r5 = await repo.indexSpot(ttl: 0)
        XCTAssertTrue(r5.ok)
        XCTAssertEqual(r5.source, "eastmoney", "熔断过期后应恢复主数据源东财")
    }

    @MainActor
    func testOfflineRetentionStaleMarkingAndRecovery() async throws {
        MockURLProtocol.lock.withLock { MockURLProtocol.requestCount = 0 }
        MockURLProtocol.handler = { req in
            let json = #"{"data":{"diff":[{"f2":3640.0,"f3":0.25,"f4":9.0,"f6":1e11,"f12":"000001","f14":"上证指数","f18":3631.0}]}}"#
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, json.data(using: .utf8)!)
        }

        let db = try MimiDatabase(path: ":memory:")
        let provider = MarketDataProvider(db: db, session: makeMockSession())
        let repo = MarketRepository(db: db, provider: provider)
        let net = MockNetworkMonitor()
        let auto = MarketAutomationService(repo: repo, networkMonitor: net)

        // 1. 首次上线拉取成功
        await auto.onAppBecameActive()
        XCTAssertEqual(auto.indices.count, 1)
        XCTAssertFalse(auto.isStaleData)
        XCTAssertFalse(auto.isOffline)

        // 2. 断网：保留最后一次有效数据，但明确标记为延迟/离线缓存
        net.simulate(online: false)
        await auto.handleNetworkChange(online: false)
        XCTAssertTrue(auto.isOffline)
        XCTAssertTrue(auto.isStaleData)
        XCTAssertEqual(auto.indices.count, 1, "断网时必须保留最后一次有效数据")
        XCTAssertTrue(auto.marketStatusLabel.contains("离线缓存"))

        // 3. 恢复网络：自动补齐刷新并清除过期标记
        net.simulate(online: true)
        await auto.handleNetworkChange(online: true)
        XCTAssertFalse(auto.isOffline)
        XCTAssertFalse(auto.isStaleData)
        XCTAssertEqual(auto.indices.count, 1)
    }

    @MainActor
    func testSettingsPersistenceAndPhaseScheduling() async throws {
        let db = try MimiDatabase(path: ":memory:")
        let repo = MarketRepository(db: db)
        let net = MockNetworkMonitor()
        let auto = MarketAutomationService(repo: repo, networkMonitor: net)

        XCTAssertTrue(auto.autoRefreshEnabled, "自动刷新默认应开启")
        XCTAssertEqual(auto.refreshIntervalSeconds, 30)

        auto.autoRefreshEnabled = false
        auto.refreshIntervalSeconds = 60

        // 重新初始化验证持久化恢复
        let auto2 = MarketAutomationService(repo: repo, networkMonitor: net)
        XCTAssertFalse(auto2.autoRefreshEnabled)
        XCTAssertEqual(auto2.refreshIntervalSeconds, 60)

        // 验证盘中 / 收盘后 TTL 策略差异
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let tradingDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 10, minute: 30))!
        let closedDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 16, minute: 0))!
        XCTAssertLessThan(auto2.effectiveTTL(now: tradingDate), auto2.effectiveTTL(now: closedDate))
    }
}
