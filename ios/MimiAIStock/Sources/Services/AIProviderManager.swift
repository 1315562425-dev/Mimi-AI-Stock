import Foundation

public enum AIModelKind: String, CaseIterable, Codable, Identifiable, Equatable {
    case openai = "openai"
    case gemini = "gemini"
    case deepseek = "deepseek"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openai: return "OpenAI GPT"
        case .gemini: return "Google Gemini"
        case .deepseek: return "DeepSeek"
        }
    }

    public var defaultModelId: String {
        switch self {
        case .openai: return "gpt-4o-mini"
        case .gemini: return "gemini-2.5-flash"
        case .deepseek: return "deepseek-v4-pro"
        }
    }

    public var keychainAccount: String {
        switch self {
        case .openai: return "openai_api_key"
        case .gemini: return "gemini_api_key"
        case .deepseek: return "deepseek_api_key"
        }
    }

    public var regionAndComplianceNote: String {
        switch self {
        case .openai:
            return "需遵守 OpenAI 官方支持地区与服务条款；若当前网络/地区不可用，请切换至其他已配置模型。"
        case .gemini:
            return "需遵守 Google Gemini API 官方支持地区与服务条款；若当前网络/地区受限，将提示原因并切换备用模型。"
        case .deepseek:
            return "直连 DeepSeek 官方接口（api.deepseek.com），无需第三方中转。"
        }
    }
}

public enum AIProviderError: Error, LocalizedError, Equatable {
    case missingAPIKey(AIModelKind)
    case providerDisabled(AIModelKind)
    case invalidAPIKey(AIModelKind, String)
    case regionBlocked(AIModelKind, String)
    case rateLimited(AIModelKind, String)
    case serverError(AIModelKind, Int, String)
    case timeout(AIModelKind, String)
    case networkError(AIModelKind, String)
    case invalidResponse(AIModelKind, String)
    case budgetExceeded(String)
    case autoAIDisabled

    public var isFailoverEligible: Bool {
        switch self {
        case .timeout, .networkError, .rateLimited, .serverError, .regionBlocked:
            return true
        case .missingAPIKey, .providerDisabled, .invalidAPIKey, .invalidResponse, .budgetExceeded, .autoAIDisabled:
            return false
        }
    }

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let k): return "\(k.displayName) 未配置 API Key"
        case .providerDisabled(let k): return "\(k.displayName) 已被用户关闭"
        case .invalidAPIKey(let k, let msg): return "\(k.displayName) API Key 无效或未授权，请检查配置（\(msg)）"
        case .regionBlocked(let k, let msg): return "\(k.displayName) 当前地区/服务条款不可用（\(msg)）"
        case .rateLimited(let k, let msg): return "\(k.displayName) 触发限流（\(msg)）"
        case .serverError(let k, let code, let msg): return "\(k.displayName) 服务端异常 HTTP \(code)（\(msg)）"
        case .timeout(let k, let msg): return "\(k.displayName) 请求超时（\(msg)）"
        case .networkError(let k, let msg): return "\(k.displayName) 网络连接失败（\(msg)）"
        case .invalidResponse(let k, let msg): return "\(k.displayName) 返回格式异常（\(msg)）"
        case .budgetExceeded(let msg): return msg
        case .autoAIDisabled: return "已关闭自动大模型调用（仅使用本地量化引擎）"
        }
    }
}

public enum AIThinkingMode: String, Codable, Equatable {
    case standard = "标准模式"
    case deepThinking = "深度思考"
}

public enum AITaskComplexity: String, Codable, Equatable {
    case standardTop5 = "Top5自动分析"
    case complexSingleStock = "复杂个股深度分析"
    case complexStrategyResearch = "复杂策略研究"
    case holdingDiagnosis = "持仓智能诊断"
    case dailyReview = "每日收盘复盘"
}

public struct DeepSeekModelStatus: Codable, Equatable {
    public let availableModels: [String]
    public let isFlashAvailable: Bool
    public let isProAvailable: Bool
    public let checkedAt: String
    public let statusMessage: String
}

public struct AIProviderRawResponse: Equatable {
    public let content: String
    public let actualModelId: String
    public let promptTokens: Int
    public let completionTokens: Int
    public let reasoningTokens: Int
    public let totalTokens: Int

    public init(
        content: String,
        actualModelId: String = "",
        promptTokens: Int,
        completionTokens: Int,
        reasoningTokens: Int = 0,
        totalTokens: Int
    ) {
        self.content = content
        self.actualModelId = actualModelId
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.reasoningTokens = reasoningTokens
        self.totalTokens = totalTokens
    }
}

public struct AIProviderTestResult: Equatable {
    public let kind: AIModelKind
    public let ok: Bool
    public let message: String
    public let latencyMs: Int
}

public protocol AIProvider {
    var kind: AIModelKind { get }
    var modelId: String { get }
    func completeJSON(apiKey: String, systemPrompt: String, userPrompt: String, timeout: TimeInterval) async throws -> AIProviderRawResponse
    func completeJSON(apiKey: String, systemPrompt: String, userPrompt: String, thinkingMode: AIThinkingMode, maxTokens: Int, timeout: TimeInterval) async throws -> AIProviderRawResponse
    func testConnection(apiKey: String) async -> AIProviderTestResult
}

public extension AIProvider {
    func completeJSON(apiKey: String, systemPrompt: String, userPrompt: String, thinkingMode: AIThinkingMode, maxTokens: Int, timeout: TimeInterval) async throws -> AIProviderRawResponse {
        try await completeJSON(apiKey: apiKey, systemPrompt: systemPrompt, userPrompt: userPrompt, timeout: timeout)
    }
}

// MARK: - OpenAIProvider
public final class OpenAIProvider: AIProvider {
    public static let endpoint = "https://api.openai.com/v1/chat/completions"
    public let kind: AIModelKind = .openai
    public let modelId: String
    private let transport: DeepSeekHTTPTransport

    public init(modelId: String = AIModelKind.openai.defaultModelId, transport: DeepSeekHTTPTransport = URLSessionDeepSeekTransport()) {
        self.modelId = modelId
        self.transport = transport
    }

    public func completeJSON(apiKey: String, systemPrompt: String, userPrompt: String, timeout: TimeInterval = 25) async throws -> AIProviderRawResponse {
        guard let url = URL(string: Self.endpoint) else { throw AIProviderError.invalidResponse(.openai, "URL无效") }
        let payload: [String: Any] = [
            "model": modelId,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ],
            "temperature": 0.2,
            "response_format": ["type": "json_object"]
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let headers = ["Authorization": "Bearer \(apiKey)", "Content-Type": "application/json"]
        let (data, code) = try await performTransport(url: url, headers: headers, body: body, timeout: timeout)
        return try parseOpenAICompatible(kind: .openai, data: data, statusCode: code)
    }

    public func testConnection(apiKey: String) async -> AIProviderTestResult {
        let t0 = Date()
        do {
            _ = try await completeJSON(apiKey: apiKey, systemPrompt: "Return JSON {\"ok\":true}", userPrompt: "ping", timeout: 15)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return AIProviderTestResult(kind: .openai, ok: true, message: "OpenAI 连接成功（\(modelId)）", latencyMs: ms)
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return AIProviderTestResult(kind: .openai, ok: false, message: error.localizedDescription, latencyMs: ms)
        }
    }

    private func performTransport(url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> (Data, Int) {
        do {
            return try await transport.postJSON(url: url, headers: headers, body: body, timeout: timeout)
        } catch let err as DeepSeekError {
            switch err {
            case .networkError(let m) where m.contains("超时"):
                throw AIProviderError.timeout(.openai, m)
            default:
                throw AIProviderError.networkError(.openai, err.localizedDescription)
            }
        } catch {
            throw AIProviderError.networkError(.openai, error.localizedDescription)
        }
    }
}

// MARK: - GeminiProvider
public final class GeminiProvider: AIProvider {
    public let kind: AIModelKind = .gemini
    public let modelId: String
    private let transport: DeepSeekHTTPTransport

    public init(modelId: String = AIModelKind.gemini.defaultModelId, transport: DeepSeekHTTPTransport = URLSessionDeepSeekTransport()) {
        self.modelId = modelId
        self.transport = transport
    }

    public func completeJSON(apiKey: String, systemPrompt: String, userPrompt: String, timeout: TimeInterval = 25) async throws -> AIProviderRawResponse {
        let endpoint = "https://generativelanguage.googleapis.com/v1beta/models/\(modelId):generateContent"
        guard let url = URL(string: endpoint) else { throw AIProviderError.invalidResponse(.gemini, "URL无效") }
        let payload: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": [["role": "user", "parts": [["text": userPrompt]]]],
            "generationConfig": ["temperature": 0.2, "responseMimeType": "application/json"]
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        // 使用 Header 传递 API Key，避免出现在 URL 或网络日志中
        let headers = ["x-goog-api-key": apiKey, "Content-Type": "application/json"]
        let (data, code): (Data, Int)
        do {
            (data, code) = try await transport.postJSON(url: url, headers: headers, body: body, timeout: timeout)
        } catch let err as DeepSeekError {
            switch err {
            case .networkError(let m) where m.contains("超时"):
                throw AIProviderError.timeout(.gemini, m)
            default:
                throw AIProviderError.networkError(.gemini, err.localizedDescription)
            }
        } catch {
            throw AIProviderError.networkError(.gemini, error.localizedDescription)
        }

        if code == 401 {
            throw AIProviderError.invalidAPIKey(.gemini, "HTTP 401")
        }
        if code == 403 {
            let txt = String(data: data, encoding: .utf8) ?? ""
            if txt.lowercased().contains("location") || txt.lowercased().contains("region") || txt.lowercased().contains("country") {
                throw AIProviderError.regionBlocked(.gemini, "当前地区不支持 Gemini API")
            }
            throw AIProviderError.invalidAPIKey(.gemini, "HTTP 403")
        }
        if code == 400 {
            let txt = String(data: data, encoding: .utf8) ?? ""
            if txt.lowercased().contains("api_key_invalid") || txt.lowercased().contains("api key not valid") {
                throw AIProviderError.invalidAPIKey(.gemini, "API Key 无效")
            }
            throw AIProviderError.invalidResponse(.gemini, "HTTP 400")
        }
        if code == 429 {
            throw AIProviderError.rateLimited(.gemini, "HTTP 429 配额或速率受限")
        }
        if code >= 500 {
            throw AIProviderError.serverError(.gemini, code, "Google 服务暂不可用")
        }
        guard (200...299).contains(code) else {
            throw AIProviderError.networkError(.gemini, "HTTP \(code)")
        }

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = obj["candidates"] as? [[String: Any]],
              let contentObj = candidates.first?["content"] as? [String: Any],
              let parts = contentObj["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw AIProviderError.invalidResponse(.gemini, "缺少 candidates.content.parts.text")
        }
        let meta = obj["usageMetadata"] as? [String: Any]
        let pt = (meta?["promptTokenCount"] as? Int) ?? 0
        let ct = (meta?["candidatesTokenCount"] as? Int) ?? 0
        let tt = (meta?["totalTokenCount"] as? Int) ?? (pt + ct)
        return AIProviderRawResponse(content: text, promptTokens: pt, completionTokens: ct, totalTokens: tt)
    }

    public func testConnection(apiKey: String) async -> AIProviderTestResult {
        let t0 = Date()
        do {
            _ = try await completeJSON(apiKey: apiKey, systemPrompt: "Return JSON {\"ok\":true}", userPrompt: "ping", timeout: 15)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return AIProviderTestResult(kind: .gemini, ok: true, message: "Gemini 连接成功（\(modelId)）", latencyMs: ms)
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return AIProviderTestResult(kind: .gemini, ok: false, message: error.localizedDescription, latencyMs: ms)
        }
    }
}

// MARK: - DeepSeekProvider
public final class DeepSeekProvider: AIProvider {
    public let kind: AIModelKind = .deepseek
    public let modelId: String
    private let transport: DeepSeekHTTPTransport

    public init(modelId: String = AIModelKind.deepseek.defaultModelId, transport: DeepSeekHTTPTransport = URLSessionDeepSeekTransport()) {
        self.modelId = modelId
        self.transport = transport
    }

    public func completeJSON(apiKey: String, systemPrompt: String, userPrompt: String, timeout: TimeInterval = 25) async throws -> AIProviderRawResponse {
        try await completeJSON(apiKey: apiKey, systemPrompt: systemPrompt, userPrompt: userPrompt, thinkingMode: .standard, maxTokens: 1200, timeout: timeout)
    }

    public func completeJSON(apiKey: String, systemPrompt: String, userPrompt: String, thinkingMode: AIThinkingMode, maxTokens: Int, timeout: TimeInterval = 30) async throws -> AIProviderRawResponse {
        guard let url = URL(string: DeepSeekService.officialEndpoint) else { throw AIProviderError.invalidResponse(.deepseek, "URL无效") }
        var payload: [String: Any] = [
            "model": modelId,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ],
            "temperature": 0.2,
            "max_tokens": maxTokens,
            "response_format": ["type": "json_object"]
        ]
        if thinkingMode == .deepThinking {
            payload["reasoning_effort"] = "medium"
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let headers = ["Authorization": "Bearer \(apiKey)", "Content-Type": "application/json"]
        let (data, code): (Data, Int)
        do {
            (data, code) = try await transport.postJSON(url: url, headers: headers, body: body, timeout: timeout)
        } catch let err as DeepSeekError {
            switch err {
            case .networkError(let m) where m.contains("超时"):
                throw AIProviderError.timeout(.deepseek, m)
            default:
                throw AIProviderError.networkError(.deepseek, err.localizedDescription)
            }
        } catch {
            throw AIProviderError.networkError(.deepseek, error.localizedDescription)
        }
        return try parseOpenAICompatible(kind: .deepseek, data: data, statusCode: code)
    }

    public func testConnection(apiKey: String) async -> AIProviderTestResult {
        let t0 = Date()
        do {
            _ = try await completeJSON(apiKey: apiKey, systemPrompt: "Return JSON {\"ok\":true}", userPrompt: "ping", timeout: 15)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return AIProviderTestResult(kind: .deepseek, ok: true, message: "DeepSeek 连接成功（\(modelId)）", latencyMs: ms)
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            return AIProviderTestResult(kind: .deepseek, ok: false, message: error.localizedDescription, latencyMs: ms)
        }
    }
}

private func parseOpenAICompatible(kind: AIModelKind, data: Data, statusCode: Int) throws -> AIProviderRawResponse {
    if statusCode == 401 {
        throw AIProviderError.invalidAPIKey(kind, "HTTP 401")
    }
    if statusCode == 403 {
        let txt = String(data: data, encoding: .utf8) ?? ""
        if txt.lowercased().contains("country") || txt.lowercased().contains("region") || txt.lowercased().contains("unsupported") {
            throw AIProviderError.regionBlocked(kind, "当前地区不支持该服务")
        }
        throw AIProviderError.invalidAPIKey(kind, "HTTP 403")
    }
    if statusCode == 402 {
        throw AIProviderError.rateLimited(kind, "账户余额不足")
    }
    if statusCode == 429 {
        throw AIProviderError.rateLimited(kind, "HTTP 429 请求限流")
    }
    if statusCode >= 500 {
        throw AIProviderError.serverError(kind, statusCode, "服务端异常")
    }
    guard (200...299).contains(statusCode) else {
        throw AIProviderError.networkError(kind, "HTTP \(statusCode)")
    }
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let choices = obj["choices"] as? [[String: Any]],
          let msg = choices.first?["message"] as? [String: Any],
          let content = msg["content"] as? String else {
        throw AIProviderError.invalidResponse(kind, "缺少 choices.message.content")
    }
    let actualModel = (obj["model"] as? String) ?? kind.defaultModelId
    let usage = obj["usage"] as? [String: Any]
    let pt = (usage?["prompt_tokens"] as? Int) ?? 0
    let ct = (usage?["completion_tokens"] as? Int) ?? 0
    let tt = (usage?["total_tokens"] as? Int) ?? (pt + ct)
    let details = usage?["completion_tokens_details"] as? [String: Any]
    let rt = (details?["reasoning_tokens"] as? Int) ?? 0
    return AIProviderRawResponse(content: content, actualModelId: actualModel, promptTokens: pt, completionTokens: ct, reasoningTokens: rt, totalTokens: tt)
}

// MARK: - 多模型配置、状态与统一调度中心

public struct MultiAIConfig: Codable, Equatable {
    public var primary: AIModelKind = .deepseek
    public var fallbackOrder: [AIModelKind] = [.deepseek, .gemini, .openai]
    public var autoFailover: Bool = true
    public var autoAIEnabled: Bool = true
    public var enabledProviders: [String: Bool] = [
        AIModelKind.openai.rawValue: false,
        AIModelKind.gemini.rawValue: false,
        AIModelKind.deepseek.rawValue: true
    ]
    public var modelIds: [String: String] = [
        AIModelKind.openai.rawValue: AIModelKind.openai.defaultModelId,
        AIModelKind.gemini.rawValue: AIModelKind.gemini.defaultModelId,
        AIModelKind.deepseek.rawValue: AIModelKind.deepseek.defaultModelId
    ]
    public var twoModelJudge: AIModelKind = .openai
    public var allowDegradeOnFailure: Bool = true
    public var dailyBudgetUSD: Double = 2.0
    public var dailyCallLimit: Int = 40
    public var dailyTokenLimit: Int = 120_000
    public var allowDeepThinking: Bool = true
    public var deepThinkingMaxTokens: Int = 2400
    public var standardMaxTokens: Int = 1200

    public init() {}

    public func isEnabled(_ kind: AIModelKind) -> Bool {
        if let v = enabledProviders[kind.rawValue] { return v }
        return kind == .deepseek
    }

    public func modelId(for kind: AIModelKind) -> String {
        modelIds[kind.rawValue] ?? kind.defaultModelId
    }
}

public struct AIProviderStatus: Codable, Equatable {
    public let kind: AIModelKind
    public var isConfigured: Bool
    public var maskedKey: String
    public var lastCallAt: String
    public var lastResult: String
    public var lastError: String
    public var totalTokensToday: Int
    public var callsToday: Int
}

public struct AIUnifiedCallResult: Equatable {
    public let content: String
    public let usedProvider: AIModelKind
    public let requestedModelId: String
    public let usedModelId: String
    public let wasRoutedToFlash: Bool
    public let thinkingMode: AIThinkingMode
    public let fromCache: Bool
    public let didFailover: Bool
    public let failoverNotice: String
    public let promptTokens: Int
    public let completionTokens: Int
    public let reasoningTokens: Int
    public let totalTokens: Int
    public let estimatedCostUSD: Double
    public let analyzedAt: String
}

public struct ProviderMetricRow: Codable, Equatable, Identifiable {
    public var id: String { "\(provider)_\(modelId)" }
    public let provider: String
    public let modelId: String
    public let calls: Int
    public let failures: Int
    public let cacheHits: Int
    public let promptTokens: Int
    public let completionTokens: Int
    public let totalTokens: Int
    public let costUSD: Double
    public let avgLatencyMs: Double
    public let lastError: String
}

public struct ProviderMetricsSummary: Codable, Equatable {
    public let tradeDate: String
    public let totalCalls: Int
    public let totalFailures: Int
    public let totalCacheHits: Int
    public let totalTokens: Int
    public let totalCostUSD: Double
    public let cacheHitRatePct: Double
    public let dailyBudgetUSD: Double
    public let budgetExceeded: Bool
    public let byProvider: [ProviderMetricRow]
}

public final class AIProviderManager {
    private static let configKVKey = "multi_ai_config_v1"
    private static let statusKVPrefix = "multi_ai_status_"
    private static let usageKVPrefix = "multi_ai_usage_"
    private static let cacheKVPrefix = "multi_ai_cache_"
    private static let dsModelsKVKey = "deepseek_official_models_status_v1"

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

    // MARK: - Keychain 读写与脱敏
    @discardableResult
    public func saveAPIKey(_ rawKey: String, for kind: AIModelKind) -> Bool {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return keychain.save(key: kind.keychainAccount, value: trimmed)
    }

    public func loadAPIKey(for kind: AIModelKind) -> String? {
        guard let v = keychain.load(key: kind.keychainAccount)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !v.isEmpty else { return nil }
        return v
    }

    @discardableResult
    public func deleteAPIKey(for kind: AIModelKind) -> Bool {
        keychain.delete(key: kind.keychainAccount)
    }

    public func hasAPIKey(for kind: AIModelKind) -> Bool {
        loadAPIKey(for: kind) != nil
    }

    public func maskedAPIKey(for kind: AIModelKind) -> String {
        guard let k = loadAPIKey(for: kind), k.count >= 8 else { return "未配置" }
        return "\(k.prefix(4))****\(k.suffix(4))"
    }

    public func sanitize(_ text: String) -> String {
        var out = text
        for kind in AIModelKind.allCases {
            if let key = loadAPIKey(for: kind), !key.isEmpty {
                out = out.replacingOccurrences(of: key, with: "[REDACTED]")
            }
        }
        return out
    }

    // MARK: - 配置与状态
    public func loadConfig() -> MultiAIConfig {
        if let json = try? db.getKV(Self.configKVKey),
           let data = json.data(using: .utf8),
           let cfg = try? JSONDecoder().decode(MultiAIConfig.self, from: data) {
            return cfg
        }
        return MultiAIConfig()
    }

    public func saveConfig(_ cfg: MultiAIConfig) {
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

    public func providerStatus(for kind: AIModelKind) -> AIProviderStatus {
        let today = todayDateString()
        let usage = loadProviderUsage(kind: kind, date: today)
        let saved = loadSavedStatus(kind: kind)
        return AIProviderStatus(
            kind: kind,
            isConfigured: hasAPIKey(for: kind),
            maskedKey: maskedAPIKey(for: kind),
            lastCallAt: saved.lastCallAt,
            lastResult: saved.lastResult,
            lastError: saved.lastError,
            totalTokensToday: usage.tokens,
            callsToday: usage.calls
        )
    }

    private func loadSavedStatus(kind: AIModelKind) -> (lastCallAt: String, lastResult: String, lastError: String) {
        let key = "\(Self.statusKVPrefix)\(kind.rawValue)"
        if let json = try? db.getKV(key),
           let data = json.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            return (dict["at"] ?? "--", dict["res"] ?? "未调用", dict["err"] ?? "")
        }
        return ("--", "未调用", "")
    }

    private func saveStatus(kind: AIModelKind, result: String, error: String) {
        let safeErr = sanitize(error)
        let dict: [String: String] = ["at": MimiDatabase.nowString(), "res": result, "err": safeErr]
        if let data = try? JSONSerialization.data(withJSONObject: dict), let str = String(data: data, encoding: .utf8) {
            try? db.setKV("\(Self.statusKVPrefix)\(kind.rawValue)", value: str)
        }
    }

    private func loadProviderUsage(kind: AIModelKind, date: String) -> (calls: Int, tokens: Int, costUSD: Double) {
        let key = "\(Self.usageKVPrefix)\(date)_\(kind.rawValue)"
        if let json = try? db.getKV(key),
           let data = json.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let c = (dict["calls"] as? Int) ?? 0
            let t = (dict["tokens"] as? Int) ?? 0
            let usd = (dict["costUSD"] as? Double) ?? 0.0
            return (c, t, usd)
        }
        return (0, 0, 0.0)
    }

    public func totalUsageToday() -> (calls: Int, tokens: Int) {
        let today = todayDateString()
        var c = 0, t = 0
        for kind in AIModelKind.allCases {
            let u = loadProviderUsage(kind: kind, date: today)
            c += u.calls
            t += u.tokens
        }
        return (c, t)
    }

    public func totalCostTodayUSD() -> Double {
        let today = todayDateString()
        return AIModelKind.allCases.reduce(0.0) { $0 + loadProviderUsage(kind: $1, date: today).costUSD }
    }

    private func recordUsage(kind: AIModelKind, tokens: Int, costUSD: Double) {
        budgetLock.lock()
        defer { budgetLock.unlock() }
        let today = todayDateString()
        let cur = loadProviderUsage(kind: kind, date: today)
        let dict: [String: Any] = ["calls": cur.calls + 1, "tokens": cur.tokens + tokens, "costUSD": cur.costUSD + costUSD]
        if let data = try? JSONSerialization.data(withJSONObject: dict), let str = String(data: data, encoding: .utf8) {
            try? db.setKV("\(Self.usageKVPrefix)\(today)_\(kind.rawValue)", value: str)
        }
    }

    public func cachedDeepSeekModelStatus() -> DeepSeekModelStatus? {
        guard let json = try? db.getKV(Self.dsModelsKVKey),
              let data = json.data(using: .utf8),
              let st = try? JSONDecoder().decode(DeepSeekModelStatus.self, from: data) else {
            return nil
        }
        return st
    }

    /// 调用前检查 DeepSeek 官方 /models 接口，确认 Flash / Pro 实际可用状态
    public func checkDeepSeekOfficialModels() async -> DeepSeekModelStatus {
        let now = MimiDatabase.nowString()
        guard let key = loadAPIKey(for: .deepseek),
              let url = URL(string: "https://api.deepseek.com/models") else {
            let st = DeepSeekModelStatus(
                availableModels: [], isFlashAvailable: false, isProAvailable: false,
                checkedAt: now, statusMessage: "未配置 DeepSeek API Key，无法查询官方模型状态"
            )
            return st
        }
        do {
            let (data, code) = try await transport.getJSON(url: url, headers: ["Authorization": "Bearer \(key)"], timeout: 12)
            guard (200...299).contains(code),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = obj["data"] as? [[String: Any]] else {
                let st = DeepSeekModelStatus(
                    availableModels: [], isFlashAvailable: false, isProAvailable: false,
                    checkedAt: now, statusMessage: "查询官方 /models 失败（HTTP \(code)）"
                )
                return st
            }
            let ids = items.compactMap { $0["id"] as? String }
            let hasFlash = ids.contains(where: { $0.contains("flash") })
            let hasPro = ids.contains(where: { $0.contains("pro") })
            let msg = "官方在线模型：\(ids.joined(separator: ", "))"
            let st = DeepSeekModelStatus(
                availableModels: ids, isFlashAvailable: hasFlash, isProAvailable: hasPro,
                checkedAt: now, statusMessage: msg
            )
            if let encoded = try? JSONEncoder().encode(st), let str = String(data: encoded, encoding: .utf8) {
                try? db.setKV(Self.dsModelsKVKey, value: str)
            }
            return st
        } catch {
            return DeepSeekModelStatus(
                availableModels: [], isFlashAvailable: false, isProAvailable: false,
                checkedAt: now, statusMessage: "查询官方模型状态失败：\(sanitize(error.localizedDescription))"
            )
        }
    }

    private func resolveModelId(for kind: AIModelKind, cfg: MultiAIConfig, complexity: AITaskComplexity) throws -> (requested: String, effective: String, routedToFlash: Bool) {
        var req = cfg.modelId(for: kind)
        if kind == .deepseek {
            // 严禁使用已退役的 deepseek-chat / deepseek-reasoner；默认且禁止自动降级 Flash
            if req == "deepseek-chat" || req == "deepseek-reasoner" || req.isEmpty {
                req = DeepSeekModelOption.pro.rawValue
            }
            if req.contains("pro"), let st = cachedDeepSeekModelStatus(), !st.isProAvailable {
                throw AIProviderError.invalidResponse(.deepseek, "DeepSeek 官方 /models 验证显示 \(req) 暂不可用（已禁止静默降级 Flash）")
            }
        }
        return (req, req, false)
    }

    private func makeProvider(for kind: AIModelKind, modelId: String) -> AIProvider {
        switch kind {
        case .openai: return OpenAIProvider(modelId: modelId, transport: transport)
        case .gemini: return GeminiProvider(modelId: modelId, transport: transport)
        case .deepseek: return DeepSeekProvider(modelId: modelId, transport: transport)
        }
    }

    public func testConnection(for kind: AIModelKind) async -> AIProviderTestResult {
        guard let apiKey = loadAPIKey(for: kind) else {
            saveStatus(kind: kind, result: "失败", error: "未配置 API Key")
            return AIProviderTestResult(kind: kind, ok: false, message: "\(kind.displayName) 未配置 API Key", latencyMs: 0)
        }
        let cfg = loadConfig()
        let provider = makeProvider(for: kind, modelId: cfg.modelId(for: kind))
        let res = await provider.testConnection(apiKey: apiKey)
        saveStatus(kind: kind, result: res.ok ? "连接正常 (\(res.latencyMs)ms)" : "连接失败", error: res.ok ? "" : res.message)
        return res
    }

    // MARK: - 统一调用与自动故障切换（不无限重试、不伪装模型）
    public func generateJSON(
        systemPrompt: String,
        userPrompt: String,
        cacheKey: String? = nil,
        forceRefresh: Bool = false,
        complexity: AITaskComplexity = .standardTop5,
        allowDeepThinking: Bool = false
    ) async throws -> AIUnifiedCallResult {
        let cfg = loadConfig()
        guard cfg.autoAIEnabled else {
            throw AIProviderError.autoAIDisabled
        }

        let useDeepThinking = allowDeepThinking && cfg.allowDeepThinking &&
            (complexity == .complexSingleStock || complexity == .complexStrategyResearch)
        let thinkingMode: AIThinkingMode = useDeepThinking ? .deepThinking : .standard
        let maxTokens = useDeepThinking ? cfg.deepThinkingMaxTokens : cfg.standardMaxTokens

        if !forceRefresh, let cKey = cacheKey,
           let cachedJson = try? db.getKV("\(Self.cacheKVPrefix)\(cKey)"),
           let data = cachedJson.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let content = dict["content"] as? String,
           let pRaw = dict["provider"] as? String,
           let pKind = AIModelKind(rawValue: pRaw),
           let mId = dict["modelId"] as? String,
           let at = dict["analyzedAt"] as? String {
            let tmRaw = (dict["thinkingMode"] as? String) ?? AIThinkingMode.standard.rawValue
            return AIUnifiedCallResult(
                content: content, usedProvider: pKind,
                requestedModelId: (dict["requestedModelId"] as? String) ?? mId,
                usedModelId: mId,
                wasRoutedToFlash: (dict["wasRoutedToFlash"] as? Bool) ?? false,
                thinkingMode: AIThinkingMode(rawValue: tmRaw) ?? .standard,
                fromCache: true, didFailover: false, failoverNotice: "",
                promptTokens: 0, completionTokens: 0, reasoningTokens: 0, totalTokens: 0,
                estimatedCostUSD: 0.0, analyzedAt: at
            )
        }

        try budgetLock.withLock {
            let tot = totalUsageToday()
            if tot.calls + inFlightCalls >= cfg.dailyCallLimit {
                throw AIProviderError.budgetExceeded("已达今日总调用上限（\(cfg.dailyCallLimit) 次）")
            }
            if tot.tokens >= cfg.dailyTokenLimit {
                throw AIProviderError.budgetExceeded("已达今日 Token 预算上限（\(cfg.dailyTokenLimit)）")
            }
            inFlightCalls += 1
        }
        defer {
            budgetLock.withLock { inFlightCalls = max(0, inFlightCalls - 1) }
        }

        var chain: [AIModelKind] = [cfg.primary]
        if cfg.autoFailover {
            for fb in cfg.fallbackOrder where fb != cfg.primary && cfg.isEnabled(fb) && hasAPIKey(for: fb) {
                if !chain.contains(fb) { chain.append(fb) }
            }
        }

        var primaryFailureReason = ""
        for (idx, kind) in chain.enumerated() {
            let isPrimary = (idx == 0)
            guard cfg.isEnabled(kind) else {
                let err = AIProviderError.providerDisabled(kind)
                if isPrimary && (!cfg.autoFailover || chain.count == 1) { throw err }
                primaryFailureReason = err.localizedDescription
                continue
            }
            guard let key = loadAPIKey(for: kind) else {
                let err = AIProviderError.missingAPIKey(kind)
                saveStatus(kind: kind, result: "失败", error: err.localizedDescription)
                if isPrimary {
                    if !cfg.autoFailover || chain.count == 1 { throw err }
                    primaryFailureReason = err.localizedDescription
                    continue
                }
                continue
            }

            let resolved = try resolveModelId(for: kind, cfg: cfg, complexity: complexity)
            let provider = makeProvider(for: kind, modelId: resolved.effective)
            do {
                let raw = try await provider.completeJSON(
                    apiKey: key, systemPrompt: systemPrompt, userPrompt: userPrompt,
                    thinkingMode: thinkingMode, maxTokens: maxTokens, timeout: useDeepThinking ? 40 : 25
                )
                let actualModel = raw.actualModelId.isEmpty ? resolved.effective : raw.actualModelId
                let serverRoutedToFlash = (resolved.requested.contains("pro") && actualModel.contains("flash")) || resolved.routedToFlash
                let costUSD = (kind == .deepseek)
                    ? DeepSeekService.estimateCostUSD(model: actualModel, promptTokens: raw.promptTokens, completionTokens: raw.completionTokens, cacheHitTokens: 0)
                    : 0.0

                recordUsage(kind: kind, tokens: raw.totalTokens, costUSD: costUSD)
                let routeTag = serverRoutedToFlash ? " [已路由至Flash]" : ""
                saveStatus(kind: kind, result: "成功 · \(actualModel) · \(thinkingMode.rawValue)\(routeTag) (\(raw.totalTokens) tok)", error: "")
                let now = MimiDatabase.nowString()
                let didFailover = !isPrimary
                var notice = didFailover ? "\(cfg.primary.displayName) 不可用（\(primaryFailureReason)），已切换至 \(kind.displayName)" : ""
                if serverRoutedToFlash {
                    let routeMsg = "请求 \(resolved.requested) 实际由 \(actualModel) 执行"
                    notice = notice.isEmpty ? routeMsg : "\(notice)；\(routeMsg)"
                }

                if let cKey = cacheKey {
                    let cacheObj: [String: Any] = [
                        "content": raw.content, "provider": kind.rawValue,
                        "requestedModelId": resolved.requested,
                        "modelId": actualModel, "wasRoutedToFlash": serverRoutedToFlash,
                        "thinkingMode": thinkingMode.rawValue, "analyzedAt": now
                    ]
                    if let cData = try? JSONSerialization.data(withJSONObject: cacheObj),
                       let cStr = String(data: cData, encoding: .utf8) {
                        try? db.setKV("\(Self.cacheKVPrefix)\(cKey)", value: cStr)
                    }
                }

                return AIUnifiedCallResult(
                    content: raw.content, usedProvider: kind,
                    requestedModelId: resolved.requested,
                    usedModelId: actualModel,
                    wasRoutedToFlash: serverRoutedToFlash,
                    thinkingMode: thinkingMode,
                    fromCache: false, didFailover: didFailover, failoverNotice: notice,
                    promptTokens: raw.promptTokens, completionTokens: raw.completionTokens,
                    reasoningTokens: raw.reasoningTokens, totalTokens: raw.totalTokens,
                    estimatedCostUSD: costUSD, analyzedAt: now
                )
            } catch let pErr as AIProviderError {
                saveStatus(kind: kind, result: "失败", error: pErr.localizedDescription)
                // API Key 无效时不静默掩盖，直接提示用户修复配置
                if case .invalidAPIKey = pErr {
                    throw pErr
                }
                if isPrimary {
                    primaryFailureReason = pErr.localizedDescription
                    if !cfg.autoFailover || !pErr.isFailoverEligible || idx == chain.count - 1 {
                        throw pErr
                    }
                } else if idx == chain.count - 1 {
                    throw pErr
                }
            } catch {
                let wrapped = AIProviderError.networkError(kind, sanitize(error.localizedDescription))
                saveStatus(kind: kind, result: "失败", error: wrapped.localizedDescription)
                if isPrimary { primaryFailureReason = wrapped.localizedDescription }
                if !cfg.autoFailover || idx == chain.count - 1 { throw wrapped }
            }
        }

        throw AIProviderError.missingAPIKey(cfg.primary)
    }

    // MARK: - 独立模型直连调用与费用/指标落库（供三大模型联合投研调度器使用）
    public func enabledProvidersList() -> [AIModelKind] {
        let cfg = loadConfig()
        return AIModelKind.allCases.filter { cfg.isEnabled($0) }
    }

    public func isProviderAvailable(_ kind: AIModelKind) -> Bool {
        let cfg = loadConfig()
        return cfg.isEnabled(kind) && loadAPIKey(for: kind) != nil
    }

    public func setProviderEnabled(_ kind: AIModelKind, enabled: Bool) {
        var cfg = loadConfig()
        cfg.enabledProviders[kind.rawValue] = enabled
        saveConfig(cfg)
    }

    public func metricsSummary(tradeDate: String? = nil) -> ProviderMetricsSummary {
        let td = tradeDate ?? todayDateString()
        let cfg = loadConfig()
        let rows = (try? db.query("SELECT * FROM ai_provider_metrics WHERE trade_date=? ORDER BY provider ASC", params: [.text(td)])) ?? []
        let parsed: [ProviderMetricRow] = rows.map { r in
            ProviderMetricRow(
                provider: (r["provider"] as? String) ?? "",
                modelId: (r["model_id"] as? String) ?? "",
                calls: Int((r["calls"] as? Int64) ?? 0),
                failures: Int((r["failures"] as? Int64) ?? 0),
                cacheHits: Int((r["cache_hits"] as? Int64) ?? 0),
                promptTokens: Int((r["prompt_tokens"] as? Int64) ?? 0),
                completionTokens: Int((r["completion_tokens"] as? Int64) ?? 0),
                totalTokens: Int((r["total_tokens"] as? Int64) ?? 0),
                costUSD: (r["cost_usd"] as? Double) ?? 0.0,
                avgLatencyMs: (r["avg_latency_ms"] as? Double) ?? 0.0,
                lastError: (r["last_error"] as? String) ?? ""
            )
        }
        let totCalls = parsed.reduce(0) { $0 + $1.calls }
        let totFail = parsed.reduce(0) { $0 + $1.failures }
        let totCache = parsed.reduce(0) { $0 + $1.cacheHits }
        let totTok = parsed.reduce(0) { $0 + $1.totalTokens }
        let totCost = (parsed.reduce(0.0) { $0 + $1.costUSD } * 1_000_000.0).rounded() / 1_000_000.0
        let denom = totCalls + totCache
        let hitRate = denom > 0 ? ((Double(totCache) / Double(denom) * 1000.0).rounded() / 10.0) : 0.0
        let exceeded = totCost >= cfg.dailyBudgetUSD || totCalls >= cfg.dailyCallLimit || totTok >= cfg.dailyTokenLimit
        return ProviderMetricsSummary(
            tradeDate: td,
            totalCalls: totCalls,
            totalFailures: totFail,
            totalCacheHits: totCache,
            totalTokens: totTok,
            totalCostUSD: totCost,
            cacheHitRatePct: hitRate,
            dailyBudgetUSD: cfg.dailyBudgetUSD,
            budgetExceeded: exceeded,
            byProvider: parsed
        )
    }

    public func recordMetric(
        provider: AIModelKind,
        modelId: String,
        ok: Bool,
        cacheHit: Bool,
        promptTokens: Int,
        completionTokens: Int,
        totalTokens: Int,
        costUSD: Double,
        latencyMs: Int,
        error: String
    ) {
        let td = todayDateString()
        let now = MimiDatabase.nowString()
        let safeErr = sanitize(error)
        let addCalls = cacheHit ? 0 : 1
        let addFail = (ok || cacheHit) ? 0 : 1
        let addCache = cacheHit ? 1 : 0
        try? db.execute(
            """
            INSERT INTO ai_provider_metrics(
                trade_date, provider, model_id, calls, failures, cache_hits,
                prompt_tokens, completion_tokens, total_tokens, cost_usd, avg_latency_ms, last_error, updated_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(trade_date, provider, model_id) DO UPDATE SET
                calls = calls + excluded.calls,
                failures = failures + excluded.failures,
                cache_hits = cache_hits + excluded.cache_hits,
                prompt_tokens = prompt_tokens + excluded.prompt_tokens,
                completion_tokens = completion_tokens + excluded.completion_tokens,
                total_tokens = total_tokens + excluded.total_tokens,
                cost_usd = cost_usd + excluded.cost_usd,
                avg_latency_ms = CASE WHEN (calls + excluded.calls) > 0
                    THEN (avg_latency_ms * calls + excluded.avg_latency_ms) / (calls + excluded.calls)
                    ELSE 0 END,
                last_error = CASE WHEN excluded.last_error != '' THEN excluded.last_error ELSE last_error END,
                updated_at = excluded.updated_at
            """,
            params: [
                .text(td), .text(provider.rawValue), .text(modelId),
                .int(Int64(addCalls)), .int(Int64(addFail)), .int(Int64(addCache)),
                .int(Int64(promptTokens)), .int(Int64(completionTokens)), .int(Int64(totalTokens)),
                .double(costUSD), .double(Double(latencyMs)), .text(safeErr), .text(now)
            ]
        )
    }

    public func callSpecificProvider(
        _ kind: AIModelKind,
        systemPrompt: String,
        userPrompt: String,
        thinkingMode: AIThinkingMode = .standard,
        maxTokens: Int = 1800,
        timeout: TimeInterval = 35
    ) async throws -> AIUnifiedCallResult {
        let cfg = loadConfig()
        guard cfg.isEnabled(kind) else {
            throw AIProviderError.providerDisabled(kind)
        }
        let summary = metricsSummary()
        if summary.totalCalls >= cfg.dailyCallLimit {
            throw AIProviderError.budgetExceeded("已达今日总调用上限（\(cfg.dailyCallLimit) 次）")
        }
        if summary.totalCostUSD >= cfg.dailyBudgetUSD {
            throw AIProviderError.budgetExceeded(String(format: "已达今日 API 费用预算上限（$%.2f）", cfg.dailyBudgetUSD))
        }
        guard let key = loadAPIKey(for: kind) else {
            let err = AIProviderError.missingAPIKey(kind)
            saveStatus(kind: kind, result: "失败", error: err.localizedDescription)
            recordMetric(provider: kind, modelId: cfg.modelId(for: kind), ok: false, cacheHit: false,
                         promptTokens: 0, completionTokens: 0, totalTokens: 0, costUSD: 0, latencyMs: 0, error: err.localizedDescription)
            throw err
        }
        let resolved = try resolveModelId(for: kind, cfg: cfg, complexity: .complexSingleStock)
        let provider = makeProvider(for: kind, modelId: resolved.effective)
        let t0 = Date()
        do {
            let raw = try await provider.completeJSON(
                apiKey: key, systemPrompt: systemPrompt, userPrompt: userPrompt,
                thinkingMode: thinkingMode, maxTokens: maxTokens, timeout: timeout
            )
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            let actualModel = raw.actualModelId.isEmpty ? resolved.effective : raw.actualModelId
            let costUSD: Double
            if kind == .deepseek {
                costUSD = DeepSeekService.estimateCostUSD(model: actualModel, promptTokens: raw.promptTokens, completionTokens: raw.completionTokens, cacheHitTokens: 0)
            } else {
                costUSD = ((Double(raw.promptTokens) * 0.15 + Double(raw.completionTokens) * 0.60) / 1_000_000.0 * 1_000_000.0).rounded() / 1_000_000.0
            }
            recordUsage(kind: kind, tokens: raw.totalTokens, costUSD: costUSD)
            recordMetric(provider: kind, modelId: actualModel, ok: true, cacheHit: false,
                         promptTokens: raw.promptTokens, completionTokens: raw.completionTokens,
                         totalTokens: raw.totalTokens, costUSD: costUSD, latencyMs: ms, error: "")
            saveStatus(kind: kind, result: "成功 · \(actualModel) (\(raw.totalTokens) tok)", error: "")
            return AIUnifiedCallResult(
                content: raw.content, usedProvider: kind, requestedModelId: resolved.requested,
                usedModelId: actualModel, wasRoutedToFlash: false, thinkingMode: thinkingMode,
                fromCache: false, didFailover: false, failoverNotice: "",
                promptTokens: raw.promptTokens, completionTokens: raw.completionTokens,
                reasoningTokens: raw.reasoningTokens, totalTokens: raw.totalTokens,
                estimatedCostUSD: costUSD, analyzedAt: MimiDatabase.nowString()
            )
        } catch let pErr as AIProviderError {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            saveStatus(kind: kind, result: "失败", error: pErr.localizedDescription)
            recordMetric(provider: kind, modelId: resolved.effective, ok: false, cacheHit: false,
                         promptTokens: 0, completionTokens: 0, totalTokens: 0, costUSD: 0, latencyMs: ms, error: pErr.localizedDescription)
            throw pErr
        } catch {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            let wrapped = AIProviderError.networkError(kind, sanitize(error.localizedDescription))
            saveStatus(kind: kind, result: "失败", error: wrapped.localizedDescription)
            recordMetric(provider: kind, modelId: resolved.effective, ok: false, cacheHit: false,
                         promptTokens: 0, completionTokens: 0, totalTokens: 0, costUSD: 0, latencyMs: ms, error: wrapped.localizedDescription)
            throw wrapped
        }
    }
}
