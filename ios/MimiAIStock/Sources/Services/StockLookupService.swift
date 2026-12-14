import Foundation

public struct StockMatchItem: Identifiable, Equatable, Hashable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let exchangeLabel: String
    public let source: String // "本地股票库" / "本地基础资料" / "实时行情"

    public init(code: String, name: String, exchangeLabel: String, source: String) {
        self.code = code
        self.name = name
        self.exchangeLabel = exchangeLabel
        self.source = source
    }
}

public enum StockLookupOutcome: Equatable {
    case matched(StockMatchItem)
    case candidates([StockMatchItem])
    case notFound(String)
}

/// 股票代码与名称智能匹配服务（离线优先复用本地 stock_list，支持沪深北及科创/创业板与前缀兼容，绝不编造名称）
public final class StockLookupService {
    private let db: MimiDatabase
    private let repo: MarketRepository?

    /// 常见 A 股基础资料兜底表（仅用于冷启动未拉取全市场列表时的本地离线匹配）
    private static let builtinBasics: [String: String] = [
        "600519": "贵州茅台",
        "000001": "平安银行",
        "300750": "宁德时代",
        "600036": "招商银行",
        "601318": "中国平安",
        "000858": "五粮液",
        "002594": "比亚迪",
        "600900": "长江电力",
        "601012": "隆基绿能",
        "688981": "中芯国际",
        "688111": "金山办公",
        "300059": "东方财富",
        "002415": "海康威视",
        "600276": "恒瑞医药",
        "601899": "紫金矿业",
        "430047": "诺思兰德",
        "835185": "贝特瑞"
    ]

    public init(db: MimiDatabase, repo: MarketRepository? = nil) {
        self.db = db
        self.repo = repo
    }

    public static func exchangeDisplayName(for code: String) -> String {
        let norm = MarketRules.normalizeCode(code)
        switch MarketRules.boardOf(code: norm) {
        case .main:
            return norm.hasPrefix("6") ? "沪市主板" : "深市主板"
        case .chinext: return "创业板"
        case .star: return "科创板"
        case .bj: return "北交所"
        }
    }

    public static func normalizeInput(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        for prefix in ["SH", "SZ", "BJ"] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(2))
            }
        }
        if s.hasPrefix(".") { s = String(s.dropFirst()) }
        if let dotIdx = s.firstIndex(of: ".") {
            s = String(s[..<dotIdx])
        }
        return s.filter { $0.isNumber || $0.isLetter }
    }

    private func loadLocalCatalog() -> [String: (name: String, source: String)] {
        var map: [String: (name: String, source: String)] = [:]
        for (c, n) in Self.builtinBasics {
            map[c] = (n, "本地基础资料")
        }
        if let rows = try? db.query("SELECT code, name FROM stock_list WHERE name IS NOT NULL AND name != ''") {
            for r in rows {
                if let c = r["code"] as? String, let n = r["name"] as? String {
                    let norm = MarketRules.normalizeCode(c)
                    if !norm.isEmpty && !n.isEmpty {
                        map[norm] = (n, "本地股票库")
                    }
                }
            }
        }
        if let rows = try? db.query("SELECT code, name FROM candidates WHERE name IS NOT NULL AND name != ''") {
            for r in rows {
                if let c = r["code"] as? String, let n = r["name"] as? String {
                    let norm = MarketRules.normalizeCode(c)
                    if map[norm] == nil && !norm.isEmpty && !n.isEmpty {
                        map[norm] = (n, "本地候选池")
                    }
                }
            }
        }
        return map
    }

    /// 同步本地匹配（支持代码精确/前缀匹配与名称反向搜索）
    public func searchLocal(query rawQuery: String, limit: Int = 12) -> StockLookupOutcome {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .candidates([]) }

        let catalog = loadLocalCatalog()
        let normCode = Self.normalizeInput(trimmed)
        let isDigitQuery = !normCode.isEmpty && normCode.allSatisfy { $0.isNumber }

        if isDigitQuery && normCode.count == 6 {
            if let hit = catalog[normCode] {
                return .matched(StockMatchItem(
                    code: normCode,
                    name: hit.name,
                    exchangeLabel: Self.exchangeDisplayName(for: normCode),
                    source: hit.source
                ))
            }
            return .notFound("未在本地股票库中查到代码 \(normCode)，请核对或联网查询（严禁编造股票名称）")
        }

        var matches: [StockMatchItem] = []
        let upperQ = trimmed.uppercased()
        for (code, info) in catalog {
            if (isDigitQuery && code.hasPrefix(normCode)) || info.name.uppercased().contains(upperQ) || code.contains(upperQ) {
                matches.append(StockMatchItem(
                    code: code,
                    name: info.name,
                    exchangeLabel: Self.exchangeDisplayName(for: code),
                    source: info.source
                ))
            }
        }
        matches.sort { $0.code < $1.code }
        if matches.isEmpty {
            return .notFound("未匹配到「\(trimmed)」对应的股票信息")
        }
        if matches.count == 1 && !isDigitQuery && matches[0].name.uppercased() == upperQ {
            return .matched(matches[0])
        }
        return .candidates(Array(matches.prefix(limit)))
    }

    /// 异步匹配：先查本地，本地无记录且为 6 位代码时尝试联网拉取全市场/单股名称并缓存
    public func resolve(query rawQuery: String) async -> StockLookupOutcome {
        let local = searchLocal(query: rawQuery)
        switch local {
        case .matched, .candidates:
            return local
        case .notFound(let msg):
            let norm = Self.normalizeInput(rawQuery)
            guard norm.count == 6, norm.allSatisfy({ $0.isNumber }), let repo else {
                return .notFound(msg)
            }
            let spotRes = await repo.provider.spotAll(isTradingDay: repo.isTradingDay())
            if spotRes.ok && !spotRes.items.isEmpty {
                let now = MimiDatabase.nowString()
                try? db.transaction { exec in
                    for q in spotRes.items.prefix(6000) {
                        let nc = MarketRules.normalizeCode(q.code)
                        if !nc.isEmpty && !q.name.isEmpty {
                            try exec("INSERT OR REPLACE INTO stock_list(code, name, updated_at) VALUES(?,?,?)",
                                     [.text(nc), .text(q.name), .text(now)])
                        }
                    }
                }
                if let hit = spotRes.items.first(where: { MarketRules.normalizeCode($0.code) == norm }) {
                    return .matched(StockMatchItem(
                        code: norm,
                        name: hit.name,
                        exchangeLabel: Self.exchangeDisplayName(for: norm),
                        source: spotRes.source
                    ))
                }
                return .notFound("代码 \(norm) 在全市场行情中不存在，请检查输入（不得编造名称）")
            }
            return .notFound("网络行情暂不可用且本地无代码 \(norm) 资料，查询失败（不得编造名称）")
        }
    }
}
