import Foundation
#if canImport(Security)
import Security
#endif

// MARK: - Keychain 抽象（支持真机 Keychain 与单元测试 Mock）

public protocol KeychainStoring {
    func save(key: String, value: String) -> Bool
    func load(key: String) -> String?
    func delete(key: String) -> Bool
}

public final class SystemKeychainStore: KeychainStoring {
    private let service: String

    public init(service: String = "com.mimistock.MimiAIStock.deepseek") {
        self.service = service
    }

    public func save(key: String, value: String) -> Bool {
        #if canImport(Security)
        guard let data = value.data(using: .utf8) else { return false }
        _ = delete(key: key)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
        #else
        return false
        #endif
    }

    public func load(key: String) -> String? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
        #else
        return nil
        #endif
    }

    public func delete(key: String) -> Bool {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
        #else
        return false
        #endif
    }
}

// MARK: - DeepSeek 数据模型与配置

public enum DeepSeekModelOption: String, CaseIterable, Codable {
    case flash = "deepseek-flash"
    case pro = "deepseek-v4-pro"

    public var displayName: String {
        switch self {
        case .flash: return "deepseek-flash (高性价比)"
        case .pro: return "deepseek-v4-pro (深度推理)"
        }
    }
}

public enum AnalysisOrigin: String, Codable, Equatable {
    case deepseekLive = "DeepSeek 实时"
    case deepseekCached = "DeepSeek 缓存"
    case localRule = "本地规则引擎"
}

public struct DeepSeekStockAnalysis: Codable, Equatable {
    public let code: String
    public let name: String
    public let tradeDate: String
    public let decision: String         // 买入 / 观望 / 回避
    public let alignment: String        // 一致 / 分歧
    public let reasons: [String]
    public let mainRisk: String
    public let waitCondition: String
    public let summary: String
    public let modelName: String
    public let analyzedAt: String
    public let origin: AnalysisOrigin
    public let promptTokens: Int
    public let completionTokens: Int
    public let errorMessage: String
}

public struct DeepSeekBudgetConfig: Codable, Equatable {
    public var model: String = DeepSeekModelOption.flash.rawValue
    public var dailyCallLimit: Int = 15
    public var dailyTokenLimit: Int = 50_000
    public var autoAnalyzeFormalPicks: Bool = true
}

public struct DeepSeekDailyUsage: Codable, Equatable {
    public var date: String
    public var calls: Int
    public var promptTokens: Int
    public var completionTokens: Int
    public var cacheHitTokens: Int
    public var apiTotalTokens: Int?
    public var estimatedCostUSD: Double

    public var totalTokens: Int { apiTotalTokens ?? (promptTokens + completionTokens) }
    public var estimatedCostRMB: Double { estimatedCostUSD * 7.25 }
}

public enum DeepSeekError: LocalizedError, Equatable {
    case missingAPIKey
    case invalidURL
    case dailyCallLimitReached(Int)
    case dailyTokenLimitReached(Int)
    case unauthorized
    case insufficientBalance
    case rateLimited
    case networkError(String)
    case httpError(Int, String)
    case invalidJSONResponse

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "未配置 DeepSeek API Key，请在「我的 -> DeepSeek 设置」中手动输入。"
        case .invalidURL:
            return "DeepSeek API 地址无效。"
        case .dailyCallLimitReached(let limit):
            return "已达今日调用次数上限（\(limit) 次），已自动拦截以控制费用。"
        case .dailyTokenLimitReached(let limit):
            return "已达今日 Token 上限（\(limit)），已自动拦截以控制费用。"
        case .unauthorized:
            return "DeepSeek API Key 无效或已过期（HTTP 401/403），请检查密钥。"
        case .insufficientBalance:
            return "DeepSeek 账户余额不足（HTTP 402），请前往 DeepSeek 官网充值。"
        case .rateLimited:
            return "DeepSeek 请求过于频繁（HTTP 429），请稍后再试。"
        case .networkError(let msg):
            return "网络连接异常：\(msg)"
        case .httpError(let code, let msg):
            return "DeepSeek 服务异常（HTTP \(code)）：\(msg)"
        case .invalidJSONResponse:
            return "DeepSeek 返回内容未能解析为有效 JSON，已降级为本地规则分析。"
        }
    }
}

// MARK: - HTTP 传输抽象（支持 URLSession 真实直连与测试 Mock）

public protocol DeepSeekHTTPTransport {
    func postJSON(url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> (Data, Int)
    func getJSON(url: URL, headers: [String: String], timeout: TimeInterval) async throws -> (Data, Int)
}

public extension DeepSeekHTTPTransport {
    func getJSON(url: URL, headers: [String: String], timeout: TimeInterval) async throws -> (Data, Int) {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

public final class URLSessionDeepSeekTransport: DeepSeekHTTPTransport {
    public init() {}

    public func getJSON(url: URL, headers: [String: String], timeout: TimeInterval) async throws -> (Data, Int) {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    public func postJSON(url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> (Data, Int) {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = body
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return (data, code)
        } catch let urlErr as URLError {
            if urlErr.code == .timedOut {
                throw DeepSeekError.networkError("请求超时，请检查网络")
            }
            if urlErr.code == .notConnectedToInternet {
                throw DeepSeekError.networkError("当前无网络连接")
            }
            throw DeepSeekError.networkError(urlErr.localizedDescription)
        } catch {
            throw DeepSeekError.networkError(error.localizedDescription)
        }
    }
}

// MARK: - DeepSeek 官方 API 服务（直连 HTTPS + Keychain + 缓存 + 费用控制）

public final class DeepSeekService {
    public static let officialEndpoint = "https://api.deepseek.com/chat/completions"
    private static let keyAccount = "deepseek_api_key"
    private static let configKVKey = "deepseek_budget_config"
    private static let usageKVPrefix = "deepseek_usage_"
    private static let cacheKVPrefix = "deepseek_cache_"

    private let db: MimiDatabase
    private let keychain: KeychainStoring
    private let transport: DeepSeekHTTPTransport
    public let providerManager: AIProviderManager
    private let budgetLock = NSLock()
    private var inFlightCalls: Int = 0

    public init(
        db: MimiDatabase,
        keychain: KeychainStoring = SystemKeychainStore(),
        transport: DeepSeekHTTPTransport = URLSessionDeepSeekTransport()
    ) {
        self.db = db
        self.keychain = keychain
        self.transport = transport
        self.providerManager = AIProviderManager(db: db, keychain: keychain, transport: transport)
    }

    // MARK: Keychain 管理（严禁写入源码、SQLite、日志或配置文件）
    @discardableResult
    public func saveAPIKey(_ rawKey: String) -> Bool {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return keychain.save(key: Self.keyAccount, value: trimmed)
    }

    public func loadAPIKey() -> String? {
        guard let k = keychain.load(key: Self.keyAccount)?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty else {
            return nil
        }
        return k
    }

    public func hasAPIKey() -> Bool {
        loadAPIKey() != nil
    }

    @discardableResult
    public func deleteAPIKey() -> Bool {
        keychain.delete(key: Self.keyAccount)
    }

    public func maskedAPIKey() -> String {
        guard let k = loadAPIKey() else { return "未配置" }
        if k.count <= 8 { return "****" }
        return "\(k.prefix(4))••••\(k.suffix(4))"
    }

    // MARK: 预算与每日用量统计
    public func loadConfig() -> DeepSeekBudgetConfig {
        guard let json = try? db.getKV(Self.configKVKey),
              let data = json.data(using: .utf8),
              let cfg = try? JSONDecoder().decode(DeepSeekBudgetConfig.self, from: data) else {
            return DeepSeekBudgetConfig()
        }
        return cfg
    }

    public func saveConfig(_ cfg: DeepSeekBudgetConfig) {
        if let data = try? JSONEncoder().encode(cfg), let str = String(data: data, encoding: .utf8) {
            try? db.setKV(Self.configKVKey, value: str)
        }
    }

    public func todayDateString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return f.string(from: Date())
    }

    public func loadTodayUsage() -> DeepSeekDailyUsage {
        budgetLock.lock()
        defer { budgetLock.unlock() }
        return loadTodayUsageLocked()
    }

    private func loadTodayUsageLocked() -> DeepSeekDailyUsage {
        let today = todayDateString()
        let key = "\(Self.usageKVPrefix)\(today)"
        if let json = try? db.getKV(key),
           let data = json.data(using: .utf8),
           let usage = try? JSONDecoder().decode(DeepSeekDailyUsage.self, from: data) {
            return usage
        }
        return DeepSeekDailyUsage(date: today, calls: 0, promptTokens: 0, completionTokens: 0, cacheHitTokens: 0, apiTotalTokens: 0, estimatedCostUSD: 0)
    }

    private func tryReserveCallSlot(cfg: DeepSeekBudgetConfig) throws {
        budgetLock.lock()
        defer { budgetLock.unlock() }
        let usage = loadTodayUsageLocked()
        if usage.calls + inFlightCalls >= cfg.dailyCallLimit {
            throw DeepSeekError.dailyCallLimitReached(cfg.dailyCallLimit)
        }
        if usage.totalTokens >= cfg.dailyTokenLimit {
            throw DeepSeekError.dailyTokenLimitReached(cfg.dailyTokenLimit)
        }
        inFlightCalls += 1
    }

    private func releaseCallSlot() {
        budgetLock.lock()
        inFlightCalls = max(0, inFlightCalls - 1)
        budgetLock.unlock()
    }

    private func recordUsage(model: String, promptTokens: Int, completionTokens: Int, cacheHitTokens: Int, totalTokens: Int) {
        budgetLock.lock()
        defer { budgetLock.unlock() }
        var u = loadTodayUsageLocked()
        u.calls += 1
        u.promptTokens += promptTokens
        u.completionTokens += completionTokens
        u.cacheHitTokens += cacheHitTokens
        u.apiTotalTokens = (u.apiTotalTokens ?? (u.promptTokens - promptTokens + u.completionTokens - completionTokens)) + totalTokens
        u.estimatedCostUSD += Self.estimateCostUSD(model: model, promptTokens: promptTokens, completionTokens: completionTokens, cacheHitTokens: cacheHitTokens)
        if let data = try? JSONEncoder().encode(u), let str = String(data: data, encoding: .utf8) {
            try? db.setKV("\(Self.usageKVPrefix)\(u.date)", value: str)
        }
    }

    /// DeepSeek 官方公开定价估算（默认按标准时段保守估算）
    public static func estimateCostUSD(model: String, promptTokens: Int, completionTokens: Int, cacheHitTokens: Int) -> Double {
        let uncachedIn = max(0, promptTokens - cacheHitTokens)
        if model.contains("pro") {
            return (Double(cacheHitTokens) * 0.044 + Double(uncachedIn) * 1.32 + Double(completionTokens) * 3.96) / 1_000_000.0
        }
        // deepseek-flash
        return (Double(cacheHitTokens) * 0.006 + Double(uncachedIn) * 0.30 + Double(completionTokens) * 1.20) / 1_000_000.0
    }

    // MARK: 缓存读写
    public func cachedStockAnalysis(code: String, tradeDate: String) -> DeepSeekStockAnalysis? {
        let key = "\(Self.cacheKVPrefix)stock_\(code)_\(tradeDate)"
        guard let json = try? db.getKV(key),
              let data = json.data(using: .utf8),
              let item = try? JSONDecoder().decode(DeepSeekStockAnalysis.self, from: data) else {
            return nil
        }
        return DeepSeekStockAnalysis(
            code: item.code, name: item.name, tradeDate: item.tradeDate,
            decision: item.decision, alignment: item.alignment,
            reasons: item.reasons, mainRisk: item.mainRisk, waitCondition: item.waitCondition,
            summary: item.summary, modelName: item.modelName, analyzedAt: item.analyzedAt,
            origin: .deepseekCached,
            promptTokens: item.promptTokens, completionTokens: item.completionTokens,
            errorMessage: ""
        )
    }

    private func saveStockCache(_ item: DeepSeekStockAnalysis) {
        let key = "\(Self.cacheKVPrefix)stock_\(item.code)_\(item.tradeDate)"
        if let data = try? JSONEncoder().encode(item), let str = String(data: data, encoding: .utf8) {
            try? db.setKV(key, value: str)
        }
    }

    // MARK: 测试连接
    public func testConnection() async -> (ok: Bool, message: String) {
        guard let apiKey = loadAPIKey() else {
            return (false, DeepSeekError.missingAPIKey.localizedDescription)
        }
        let cfg = loadConfig()
        do {
            try tryReserveCallSlot(cfg: cfg)
            defer { releaseCallSlot() }
            let (content, usage) = try await callChatCompletions(
                apiKey: apiKey,
                model: cfg.model,
                systemPrompt: "你是测试助手，请返回 JSON 对象 {\"ok\": true}。",
                userPrompt: "请输出 JSON：{\"ok\": true}"
            )
            recordUsage(model: cfg.model, promptTokens: usage.prompt, completionTokens: usage.completion, cacheHitTokens: usage.cacheHit, totalTokens: usage.total)
            return (true, "连接成功（模型 \(cfg.model) · 响应 \(content.count) 字符）")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: 股票独立分析（正式精选 / 候补 / 单股重测）
    public func analyzeCandidate(
        _ item: WatchlistItem,
        tradeDate: String,
        marketAdvice: String,
        forceRefresh: Bool = false
    ) async -> DeepSeekStockAnalysis {
        if !forceRefresh, let cached = cachedStockAnalysis(code: item.code, tradeDate: tradeDate) {
            return cached
        }

        let cfg = loadConfig()
        guard let apiKey = loadAPIKey() else {
            return localFallback(item, tradeDate: tradeDate, error: DeepSeekError.missingAPIKey.localizedDescription)
        }

        do {
            try tryReserveCallSlot(cfg: cfg)
        } catch {
            return localFallback(item, tradeDate: tradeDate, error: error.localizedDescription)
        }
        defer { releaseCallSlot() }

        let sysPrompt = """
        你是 A 股短线量化交易复核顾问。只基于提供的真实量化事实进行分析，严禁编造新闻、财报或盘口数据，不得修改量化评分、止损价和仓位。
        请严格以 JSON 格式输出，包含以下字段：
        {
          "decision": "买入" 或 "观望" 或 "回避",
          "alignment": "一致" 或 "分歧",
          "reasons": ["理由1", "理由2"],
          "main_risk": "最核心的1条风险提示",
          "wait_condition": "若需等待，具体的触发条件",
          "summary": "60字以内的独立判断总结"
        }
        """

        let userPrompt = """
        请分析以下 A 股短线候选（输出 JSON）：
        - 股票：\(item.code) \(item.name)
        - 交易日：\(tradeDate) | 大盘环境：\(marketAdvice)
        - 现价：\(String(format: "%.2f", item.price)) 元 | 量化评分：\(String(format: "%.1f", item.score)) 分
        - 量化状态：\(item.evaluation.stateCode.rawValue):\(item.evaluation.stateLabel)（\(item.evaluation.conclusion)）
        - 买入区间：\(item.evaluation.entryZone) | 止损：\(String(format: "%.2f", item.evaluation.stopLoss)) | 止盈：\(String(format: "%.2f", item.evaluation.takeProfit))
        - 量化依据：\(item.reasons)
        - 风险提示：\(item.evaluation.riskHint)
        """

        do {
            let (content, tok) = try await callChatCompletions(
                apiKey: apiKey, model: cfg.model, systemPrompt: sysPrompt, userPrompt: userPrompt
            )
            recordUsage(model: cfg.model, promptTokens: tok.prompt, completionTokens: tok.completion, cacheHitTokens: tok.cacheHit, totalTokens: tok.total)
            let parsed = try parseStockJSON(content)
            let result = DeepSeekStockAnalysis(
                code: item.code, name: item.name, tradeDate: tradeDate,
                decision: parsed.decision, alignment: parsed.alignment,
                reasons: parsed.reasons, mainRisk: parsed.mainRisk, waitCondition: parsed.waitCondition,
                summary: parsed.summary, modelName: cfg.model,
                analyzedAt: MimiDatabase.nowString(), origin: .deepseekLive,
                promptTokens: tok.prompt, completionTokens: tok.completion, errorMessage: ""
            )
            saveStockCache(result)
            return result
        } catch {
            return localFallback(item, tradeDate: tradeDate, error: error.localizedDescription)
        }
    }

    // MARK: 个股智能深度分析（用户主动触发，严禁编造新闻与修改量化参数）
    public struct SingleStockAIReport: Codable, Equatable {
        public let coreLogic: String
        public let patternExplanation: String
        public let sectorMarketEnv: String
        public let catalysts: String
        public let mainRisks: String
        public let shortTermSuitability: String
        public let finalOpinion: String
        public let newsNotice: String
        public let modelName: String
        public let thinkingMode: String
        public let totalTokens: Int
        public let estimatedCostUSD: Double
        public let analyzedAt: String
        public let origin: AnalysisOrigin
        public let errorMessage: String

        public init(
            coreLogic: String, patternExplanation: String, sectorMarketEnv: String,
            catalysts: String, mainRisks: String, shortTermSuitability: String,
            finalOpinion: String, newsNotice: String, modelName: String,
            thinkingMode: String = "标准模式", totalTokens: Int = 0, estimatedCostUSD: Double = 0.0,
            analyzedAt: String, origin: AnalysisOrigin, errorMessage: String
        ) {
            self.coreLogic = coreLogic; self.patternExplanation = patternExplanation; self.sectorMarketEnv = sectorMarketEnv
            self.catalysts = catalysts; self.mainRisks = mainRisks; self.shortTermSuitability = shortTermSuitability
            self.finalOpinion = finalOpinion; self.newsNotice = newsNotice; self.modelName = modelName
            self.thinkingMode = thinkingMode; self.totalTokens = totalTokens; self.estimatedCostUSD = estimatedCostUSD
            self.analyzedAt = analyzedAt; self.origin = origin; self.errorMessage = errorMessage
        }
    }

    public func analyzeSingleStock(
        code: String,
        name: String,
        tradeDate: String,
        price: Double,
        pctChg: Double,
        quantScore: Double,
        subScores: SubScores,
        entryLow: Double,
        entryHigh: Double,
        stopLoss: Double,
        takeProfit1: Double,
        conclusion: String,
        marketAdvice: String,
        reasons: [String],
        riskHints: [String],
        forceRefresh: Bool = false
    ) async -> SingleStockAIReport {
        let cacheKey = "\(Self.cacheKVPrefix)single_\(code)_\(tradeDate)"
        if !forceRefresh,
           let json = try? db.getKV(cacheKey),
           let data = json.data(using: .utf8),
           let cached = try? JSONDecoder().decode(SingleStockAIReport.self, from: data) {
            return SingleStockAIReport(
                coreLogic: cached.coreLogic,
                patternExplanation: cached.patternExplanation,
                sectorMarketEnv: cached.sectorMarketEnv,
                catalysts: cached.catalysts,
                mainRisks: cached.mainRisks,
                shortTermSuitability: cached.shortTermSuitability,
                finalOpinion: cached.finalOpinion,
                newsNotice: cached.newsNotice,
                modelName: cached.modelName,
                thinkingMode: cached.thinkingMode,
                totalTokens: cached.totalTokens,
                estimatedCostUSD: cached.estimatedCostUSD,
                analyzedAt: cached.analyzedAt,
                origin: .deepseekCached,
                errorMessage: ""
            )
        }

        let fallbackReport: (String) -> SingleStockAIReport = { err in
            let rStr = reasons.isEmpty ? "暂无明显量化加分" : reasons.joined(separator: "、")
            let riskStr = riskHints.isEmpty ? "注意短线波动与止损纪律" : riskHints.joined(separator: "、")
            return SingleStockAIReport(
                coreLogic: "量化评分 \(String(format: "%.1f", quantScore)) 分（趋势 \(Int(subScores.trend))/量价 \(Int(subScores.volAmt))/板块 \(Int(subScores.sector))/资金 \(Int(subScores.fundFlow))/形态 \(Int(subScores.pattern))），主要依据：\(rStr)。",
                patternExplanation: "现价 \(String(format: "%.2f", price)) 元，计划理想买入区间 \(String(format: "%.2f", entryLow))~\(String(format: "%.2f", entryHigh)) 元。",
                sectorMarketEnv: "大盘环境：\(marketAdvice)（未接入外部板块新闻，仅基于量化评分判断）。",
                catalysts: "未获取到可靠新闻/公告数据，仅依据量价与趋势结构。",
                mainRisks: riskStr,
                shortTermSuitability: quantScore >= 80 ? "符合 1~5 个交易日短线精选门槛，按计划执行风控。" : "未达到 80 分正式精选门槛，短线确定性一般，建议谨慎或等待。",
                finalOpinion: "本地规则引擎建议：\(conclusion)（AI 降级：\(err)）。",
                newsNotice: "未获取到可靠新闻/公告信息，未将未经核验新闻纳入分析。",
                modelName: "本地规则引擎",
                analyzedAt: MimiDatabase.nowString(),
                origin: .localRule,
                errorMessage: err
            )
        }

        let sysPrompt = """
        你是 A 股短线量化交易复核顾问。必须严格基于用户提供的真实行情、量化评分与交易计划进行分析：
        1. 严禁编造公告、新闻、财报或主力资金流向；当前未提供新闻数据时，catalysts 与 news_notice 必须明确说明未获取到可靠新闻信息。
        2. 不得修改量化评分、买入区间、止损价和止盈价。
        请严格输出 JSON：
        {
          "core_logic": "核心逻辑(50字内)",
          "pattern_explanation": "技术形态解释(50字内)",
          "sector_market_env": "板块与市场环境(40字内)",
          "catalysts": "主要催化(无新闻时写明未获取到可靠新闻)",
          "main_risks": "主要下跌风险(50字内)",
          "short_term_suitability": "是否适合1~5天短线(40字内)",
          "final_opinion": "最终操作意见(40字内)"
        }
        """

        let userPrompt = """
        股票：\(code) \(name) | 交易日：\(tradeDate)
        现价：\(String(format: "%.2f", price)) 元（\(String(format: "%+.2f%%", pctChg))） | 大盘环境：\(marketAdvice)
        量化评分：\(String(format: "%.1f", quantScore)) 分（趋势 \(subScores.trend) / 量价 \(subScores.volAmt) / 板块 \(subScores.sector) / 资金 \(subScores.fundFlow) / 形态 \(subScores.pattern) / 风险扣分 \(subScores.riskDeduct)）
        理想区间：\(String(format: "%.2f", entryLow))~\(String(format: "%.2f", entryHigh)) | 止损：\(String(format: "%.2f", stopLoss)) | 止盈1：\(String(format: "%.2f", takeProfit1))
        量化依据：\(reasons.joined(separator: "、"))
        风险提示：\(riskHints.joined(separator: "、"))
        本地量化结论：\(conclusion)
        外部新闻数据：无
        """

        do {
            let res = try await providerManager.generateJSON(
                systemPrompt: sysPrompt, userPrompt: userPrompt,
                cacheKey: "single_\(code)_\(tradeDate)", forceRefresh: forceRefresh,
                complexity: .complexSingleStock, allowDeepThinking: true
            )
            var cleaned = res.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if let s = cleaned.firstIndex(of: "{"), let e = cleaned.lastIndex(of: "}") {
                cleaned = String(cleaned[s...e])
            }
            guard let data = cleaned.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return fallbackReport("\(res.usedProvider.displayName) 返回非有效 JSON")
            }
            let cLogic = (obj["core_logic"] as? String) ?? ""
            let pExpl = (obj["pattern_explanation"] as? String) ?? ""
            let secEnv = (obj["sector_market_env"] as? String) ?? ""
            let cats = (obj["catalysts"] as? String) ?? "未获取到可靠新闻信息"
            let mRisks = (obj["main_risks"] as? String) ?? ""
            let stSuit = (obj["short_term_suitability"] as? String) ?? ""
            let fOp = (obj["final_opinion"] as? String) ?? ""
            let failoverPrefix = res.didFailover ? "[\(res.failoverNotice)] " : ""
            let modelLabel = "\(res.usedProvider.displayName) · \(res.usedModelId)"
            let report = SingleStockAIReport(
                coreLogic: failoverPrefix + cLogic,
                patternExplanation: pExpl,
                sectorMarketEnv: secEnv,
                catalysts: cats,
                mainRisks: mRisks,
                shortTermSuitability: stSuit,
                finalOpinion: fOp,
                newsNotice: "未获取到可靠新闻/公告信息，以上分析仅基于实时行情与量化模型。",
                modelName: modelLabel,
                thinkingMode: res.thinkingMode.rawValue,
                totalTokens: res.totalTokens,
                estimatedCostUSD: res.estimatedCostUSD,
                analyzedAt: res.analyzedAt,
                origin: res.fromCache ? .deepseekCached : .deepseekLive,
                errorMessage: res.failoverNotice
            )
            if let encoded = try? JSONEncoder().encode(report), let str = String(data: encoded, encoding: .utf8) {
                try? db.setKV(cacheKey, value: str)
            }
            return report
        } catch {
            return fallbackReport(error.localizedDescription)
        }
    }

    // MARK: 持仓诊断（必须由用户主动触发，且调用前展示将发送的脱敏摘要）
    public static func buildHoldingPromptPreview(holding: UserHoldingRecord, currentPrice: Double, diag: HoldingDiagnosis) -> String {
        """
        股票：\(holding.code) \(holding.name)
        成本价：\(String(format: "%.2f", holding.costPrice)) 元 | 现价：\(String(format: "%.2f", currentPrice)) 元
        持仓数量：\(holding.qty) 股 | 建仓日期：\(holding.buyDate)
        止损线：\(String(format: "%.2f", holding.stopLoss)) | 止盈1：\(String(format: "%.2f", holding.takeProfit1))
        本地诊断：\(diag.actionLabel)（\(diag.conclusion)）
        （注：仅发送以上脱敏行情与仓位参数，绝不发送姓名、账号、密码或完整数据库。）
        """
    }

    public func analyzeHolding(
        holding: UserHoldingRecord,
        currentPrice: Double,
        diag: HoldingDiagnosis
    ) async -> (ok: Bool, text: String, model: String) {
        let sysPrompt = """
        你是 A 股持仓风控顾问。请根据提供的持仓与止损止盈参数，输出 JSON 格式的操作建议：
        {"action": "继续持有/逢高减仓/严格止损/分批止盈", "reason": "核心原因", "risk": "主要风险", "next_step": "下一步具体执行建议"}
        """
        let userPrompt = "请诊断持仓并输出 JSON：\n" + Self.buildHoldingPromptPreview(holding: holding, currentPrice: currentPrice, diag: diag)

        do {
            let res = try await providerManager.generateJSON(systemPrompt: sysPrompt, userPrompt: userPrompt, cacheKey: nil, forceRefresh: true)
            var cleaned = res.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if let s = cleaned.firstIndex(of: "{"), let e = cleaned.lastIndex(of: "}") {
                cleaned = String(cleaned[s...e])
            }
            if let data = cleaned.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let action = obj["action"] as? String ?? diag.actionLabel
                let reason = obj["reason"] as? String ?? ""
                let risk = obj["risk"] as? String ?? ""
                let next = obj["next_step"] as? String ?? ""
                let label = "\(res.usedProvider.displayName) \(res.usedModelId)"
                let fo = res.didFailover ? "（\(res.failoverNotice)）\n" : ""
                let txt = "\(fo)【\(label)】建议：\(action)\n原因：\(reason)\n风险：\(risk)\n下一步：\(next)"
                return (true, txt, label)
            }
            return (false, DeepSeekError.invalidJSONResponse.localizedDescription, "本地规则引擎")
        } catch {
            return (false, error.localizedDescription, "本地规则引擎")
        }
    }

    // MARK: 每日复盘增强（用户主动触发）
    public func summarizeDailyReview(markdown: String) async -> (ok: Bool, text: String) {
        let sysPrompt = "你是 A 股短线交易复盘教练。请对今日量化复盘摘要进行点评，输出 JSON：{\"highlight\": \"今日亮点\", \"mistake_or_risk\": \"纪律风险\", \"tomorrow_plan\": \"明日应对策略\"}。"
        let snippet = String(markdown.prefix(1500))
        do {
            let res = try await providerManager.generateJSON(
                systemPrompt: sysPrompt,
                userPrompt: "请复盘以下内容并输出 JSON：\n\(snippet)",
                cacheKey: nil, forceRefresh: true
            )
            var cleaned = res.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if let s = cleaned.firstIndex(of: "{"), let e = cleaned.lastIndex(of: "}") {
                cleaned = String(cleaned[s...e])
            }
            if let data = cleaned.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let h = obj["highlight"] as? String ?? ""
                let r = obj["mistake_or_risk"] as? String ?? ""
                let t = obj["tomorrow_plan"] as? String ?? ""
                let label = "\(res.usedProvider.displayName) \(res.usedModelId)"
                let fo = res.didFailover ? "（\(res.failoverNotice)）\n" : ""
                return (true, "\(fo)【\(label) 复盘点评】\n亮点：\(h)\n风控提醒：\(r)\n明日策略：\(t)")
            }
            return (false, DeepSeekError.invalidJSONResponse.localizedDescription)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: 底层 HTTPS 请求与 JSON 解析
    private func callChatCompletions(
        apiKey: String,
        model: String,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> (content: String, tokens: (prompt: Int, completion: Int, cacheHit: Int, total: Int)) {
        guard let url = URL(string: Self.officialEndpoint) else {
            throw DeepSeekError.invalidURL
        }
        let payload: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ],
            "response_format": ["type": "json_object"],
            "temperature": 0.2,
            "max_tokens": 900,
            "stream": false
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let headers = [
            "Content-Type": "application/json",
            "Authorization": "Bearer \(apiKey)"
        ]
        let (data, statusCode) = try await transport.postJSON(url: url, headers: headers, body: body, timeout: 25.0)
        switch statusCode {
        case 200...299:
            break
        case 401, 403:
            throw DeepSeekError.unauthorized
        case 402:
            throw DeepSeekError.insufficientBalance
        case 429:
            throw DeepSeekError.rateLimited
        default:
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw DeepSeekError.httpError(statusCode, String(errBody.prefix(160)))
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let msg = first["message"] as? [String: Any],
              let content = msg["content"] as? String else {
            throw DeepSeekError.invalidJSONResponse
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DeepSeekError.invalidJSONResponse
        }
        let u = root["usage"] as? [String: Any]
        let pt = u?["prompt_tokens"] as? Int ?? 0
        let ct = u?["completion_tokens"] as? Int ?? 0
        let cht = u?["prompt_cache_hit_tokens"] as? Int ?? 0
        let tt = u?["total_tokens"] as? Int ?? (pt + ct)
        return (trimmed, (pt, ct, cht, tt))
    }

    private func parseStockJSON(_ content: String) throws -> (decision: String, alignment: String, reasons: [String], mainRisk: String, waitCondition: String, summary: String) {
        guard let data = content.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DeepSeekError.invalidJSONResponse
        }
        let dec = (obj["decision"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let validDec = ["买入", "观望", "回避"].contains(dec) ? dec : "观望"
        let align = (obj["alignment"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let validAlign = ["一致", "分歧"].contains(align) ? align : (validDec == "买入" ? "一致" : "分歧")
        let reasons = obj["reasons"] as? [String] ?? []
        let mainRisk = obj["main_risk"] as? String ?? "注意短线波动与大盘回撤风险"
        let waitCond = obj["wait_condition"] as? String ?? "等待价格进入买入区间且量能配合"
        let summary = obj["summary"] as? String ?? ""
        return (validDec, validAlign, reasons, mainRisk, waitCond, summary)
    }

    private func localFallback(_ item: WatchlistItem, tradeDate: String, error: String) -> DeepSeekStockAnalysis {
        let dec = item.evaluation.stateCode == .C ? "买入" : (item.evaluation.stateCode == .F ? "回避" : "观望")
        return DeepSeekStockAnalysis(
            code: item.code, name: item.name, tradeDate: tradeDate,
            decision: dec, alignment: "一致",
            reasons: item.reasons.isEmpty ? [item.evaluation.conclusion] : [item.reasons],
            mainRisk: item.evaluation.riskHint,
            waitCondition: item.evaluation.triggerCond,
            summary: item.evaluation.conclusion,
            modelName: "本地规则引擎",
            analyzedAt: MimiDatabase.nowString(),
            origin: .localRule,
            promptTokens: 0, completionTokens: 0,
            errorMessage: error
        )
    }
}
