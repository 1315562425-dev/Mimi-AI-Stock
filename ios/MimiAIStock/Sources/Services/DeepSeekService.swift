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
}

public final class URLSessionDeepSeekTransport: DeepSeekHTTPTransport {
    public init() {}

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
        let cfg = loadConfig()
        guard let apiKey = loadAPIKey() else {
            return (false, DeepSeekError.missingAPIKey.localizedDescription, "本地规则引擎")
        }
        do {
            try tryReserveCallSlot(cfg: cfg)
        } catch {
            return (false, error.localizedDescription, "本地规则引擎")
        }
        defer { releaseCallSlot() }

        let sysPrompt = """
        你是 A 股持仓风控顾问。请根据提供的持仓与止损止盈参数，输出 JSON 格式的操作建议：
        {"action": "继续持有/逢高减仓/严格止损/分批止盈", "reason": "核心原因", "risk": "主要风险", "next_step": "下一步具体执行建议"}
        """
        let userPrompt = "请诊断持仓并输出 JSON：\n" + Self.buildHoldingPromptPreview(holding: holding, currentPrice: currentPrice, diag: diag)

        do {
            let (content, tok) = try await callChatCompletions(apiKey: apiKey, model: cfg.model, systemPrompt: sysPrompt, userPrompt: userPrompt)
            recordUsage(model: cfg.model, promptTokens: tok.prompt, completionTokens: tok.completion, cacheHitTokens: tok.cacheHit, totalTokens: tok.total)
            if let data = content.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let action = obj["action"] as? String ?? diag.actionLabel
                let reason = obj["reason"] as? String ?? ""
                let risk = obj["risk"] as? String ?? ""
                let next = obj["next_step"] as? String ?? ""
                let txt = "【DeepSeek \(cfg.model)】建议：\(action)\n原因：\(reason)\n风险：\(risk)\n下一步：\(next)"
                return (true, txt, cfg.model)
            }
            return (false, DeepSeekError.invalidJSONResponse.localizedDescription, "本地规则引擎")
        } catch {
            return (false, error.localizedDescription, "本地规则引擎")
        }
    }

    // MARK: 每日复盘增强（用户主动触发）
    public func summarizeDailyReview(markdown: String) async -> (ok: Bool, text: String) {
        let cfg = loadConfig()
        guard let apiKey = loadAPIKey() else {
            return (false, DeepSeekError.missingAPIKey.localizedDescription)
        }
        do {
            try tryReserveCallSlot(cfg: cfg)
        } catch {
            return (false, error.localizedDescription)
        }
        defer { releaseCallSlot() }
        let sysPrompt = "你是 A 股短线交易复盘教练。请对今日量化复盘摘要进行点评，输出 JSON：{\"highlight\": \"今日亮点\", \"mistake_or_risk\": \"纪律风险\", \"tomorrow_plan\": \"明日应对策略\"}。"
        let snippet = String(markdown.prefix(1500))
        do {
            let (content, tok) = try await callChatCompletions(apiKey: apiKey, model: cfg.model, systemPrompt: sysPrompt, userPrompt: "请复盘以下内容并输出 JSON：\n\(snippet)")
            recordUsage(model: cfg.model, promptTokens: tok.prompt, completionTokens: tok.completion, cacheHitTokens: tok.cacheHit, totalTokens: tok.total)
            if let data = content.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let h = obj["highlight"] as? String ?? ""
                let r = obj["mistake_or_risk"] as? String ?? ""
                let t = obj["tomorrow_plan"] as? String ?? ""
                return (true, "【DeepSeek \(cfg.model) 复盘点评】\n亮点：\(h)\n风控提醒：\(r)\n明日策略：\(t)")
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
