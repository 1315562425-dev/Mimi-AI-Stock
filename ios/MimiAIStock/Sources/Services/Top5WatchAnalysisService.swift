import Foundation

public enum Top5AIConclusion: String, Codable, Equatable {
    case worthWatching = "值得关注"
    case considerBuying = "可以考虑买入"
    case waitPullback = "等待回踩"
    case waitBreakout = "等待突破"
    case holdWatch = "暂时持有观察"
    case notRecommended = "不建议买入"
    case insufficientData = "数据不足，暂不判断"
}

public struct Top5WatchAIReport: Identifiable, Codable, Equatable {
    public var id: String { "\(code)_\(tradeDate)" }
    public let code: String
    public let name: String
    public let tradeDate: String
    public let price: Double
    public let dataTime: String
    public let dataSource: String
    public let quantScore: Double
    public let marketRank: Int
    public let isFormalPick: Bool // 严格 >= 80 分才为 true

    // 量化与行情摘要（不改写正式量化结论）
    public let trendSummary: String
    public let shortTermStrength: String
    public let volumeCapitalNote: String
    public let sectorNote: String
    public let technicalSummary: String

    // AI 深度解读
    public let bullReasons: [String]
    public let bearReasons: [String]
    public let mainRisks: [String]
    public let aiConclusion: Top5AIConclusion
    public let worthWatching: Bool
    public let worthBuying: Bool

    // 交易计划（严格来自 TradePlanner / SmartTradePlan）
    public let entryLow: Double
    public let entryHigh: Double
    public let pullbackPrice: Double
    public let breakoutCondition: String
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let rewardRisk: Double
    public let suggestedQty: Int
    public let invalidCondition: String
    public let holdCycle: String

    // 模型与预算元信息
    public let usedProvider: String
    public let modelName: String
    public let analyzedAt: String
    public let fromCache: Bool
    public let didFailover: Bool
    public let failoverNotice: String
    public let budgetPausedNotice: String
}

/// Top5 观察股自动 AI 分析服务（即使 <80 分也自动分析，但绝不降低 80 分正式精选门槛）
public final class Top5WatchAnalysisService {
    private static let cachePrefix = "top5_watch_ai_v1_"
    private let db: MimiDatabase
    private let aiManager: AIProviderManager

    public init(db: MimiDatabase, aiManager: AIProviderManager) {
        self.db = db
        self.aiManager = aiManager
    }

    public func cachedReport(code: String, tradeDate: String, currentPrice: Double) -> Top5WatchAIReport? {
        let key = "\(Self.cachePrefix)\(code)_\(tradeDate)"
        guard let json = try? db.getKV(key),
              let data = json.data(using: .utf8),
              let rep = try? JSONDecoder().decode(Top5WatchAIReport.self, from: data) else {
            return nil
        }
        // 股价发生明显变化（>=2%）时允许重新分析，否则复用同日缓存
        if rep.price > 0 && currentPrice > 0 {
            let diffPct = abs(currentPrice - rep.price) / rep.price
            if diffPct >= 0.02 {
                return nil
            }
        }
        return rep
    }

    private func saveReport(_ rep: Top5WatchAIReport) {
        let key = "\(Self.cachePrefix)\(rep.code)_\(rep.tradeDate)"
        if let data = try? JSONEncoder().encode(rep), let str = String(data: data, encoding: .utf8) {
            try? db.setKV(key, value: str)
        }
    }

    public func analyzeTop5(
        candidates: [SelectedCandidate],
        tradeDate: String,
        dataSource: String,
        dataTime: String,
        regimeAdvice: String,
        totalEquity: Double = 10000.0,
        availCash: Double = 10000.0,
        forceRefresh: Bool = false
    ) async -> (reports: [Top5WatchAIReport], budgetPaused: Bool, statusMessage: String) {
        // 最多 5 只；不足 5 只按实际数量分析，绝不强行凑数
        let topList = Array(candidates.prefix(5))
        guard !topList.isEmpty else {
            return ([], false, "本次扫描无观察候选股")
        }

        var reports: [Top5WatchAIReport] = []
        var paused = false
        var pauseReason = ""

        for (idx, c) in topList.enumerated() {
            let rank = idx + 1
            if !forceRefresh, let cached = cachedReport(code: c.code, tradeDate: tradeDate, currentPrice: c.close) {
                let marked = Top5WatchAIReport(
                    code: cached.code, name: cached.name, tradeDate: cached.tradeDate,
                    price: cached.price, dataTime: cached.dataTime, dataSource: cached.dataSource,
                    quantScore: cached.quantScore, marketRank: rank, isFormalPick: c.scoreDetail.score >= 80.0,
                    trendSummary: cached.trendSummary, shortTermStrength: cached.shortTermStrength,
                    volumeCapitalNote: cached.volumeCapitalNote, sectorNote: cached.sectorNote,
                    technicalSummary: cached.technicalSummary,
                    bullReasons: cached.bullReasons, bearReasons: cached.bearReasons,
                    mainRisks: cached.mainRisks, aiConclusion: cached.aiConclusion,
                    worthWatching: cached.worthWatching, worthBuying: cached.worthBuying,
                    entryLow: cached.entryLow, entryHigh: cached.entryHigh,
                    pullbackPrice: cached.pullbackPrice, breakoutCondition: cached.breakoutCondition,
                    stopLoss: cached.stopLoss, takeProfit1: cached.takeProfit1,
                    takeProfit2: cached.takeProfit2, rewardRisk: cached.rewardRisk,
                    suggestedQty: cached.suggestedQty, invalidCondition: cached.invalidCondition,
                    holdCycle: cached.holdCycle, usedProvider: cached.usedProvider,
                    modelName: cached.modelName, analyzedAt: cached.analyzedAt,
                    fromCache: true, didFailover: cached.didFailover,
                    failoverNotice: cached.failoverNotice, budgetPausedNotice: ""
                )
                reports.append(marked)
                continue
            }

            let rep = await analyzeSingleWatchCandidate(
                candidate: c, rank: rank, tradeDate: tradeDate,
                dataSource: dataSource, dataTime: dataTime, regimeAdvice: regimeAdvice,
                totalEquity: totalEquity, availCash: availCash, forceRefresh: forceRefresh
            )
            if !rep.budgetPausedNotice.isEmpty {
                paused = true
                pauseReason = rep.budgetPausedNotice
            }
            reports.append(rep)
        }

        let summary: String
        if paused {
            summary = "Top5 观察股分析已暂停自动调用（\(pauseReason)），可调整预算或手动继续。"
        } else {
            summary = "已完成 Top\(reports.count) 观察股 AI 分析（正式精选 ≥80 分：\(reports.filter(\.isFormalPick).count) 只）"
        }
        return (reports, paused, summary)
    }

    public func analyzeSingleWatchCandidate(
        candidate c: SelectedCandidate,
        rank: Int,
        tradeDate: String,
        dataSource: String,
        dataTime: String,
        regimeAdvice: String,
        totalEquity: Double = 10000.0,
        availCash: Double = 10000.0,
        forceRefresh: Bool = false
    ) async -> Top5WatchAIReport {
        let p = c.tradePlan
        let riskPerShare = max(0.01, c.close - p.stopLoss)
        let tp2 = MarketRules.roundPrice(c.close + riskPerShare * 3.0)
        let qty = TradePlanner.calcPositionSize(
            totalEquity: totalEquity, availCash: availCash,
            buyPrice: c.close, stopLoss: p.stopLoss,
            account: AccountRiskConfig(initialCapital: totalEquity)
        )
        let isFormal = c.scoreDetail.score >= 80.0
        let sub = c.scoreDetail.subScores
        let trendTxt = sub.trend >= 18 ? "短中期均线多头强势" : (sub.trend >= 10 ? "站稳中期均线" : "趋势偏弱震荡")
        let strengthTxt = c.scoreDetail.score >= 80 ? "达到80分正式精选强势标准" : (c.scoreDetail.score >= 70 ? "短线次强势观察" : "短线强度一般")
        let volTxt = "量价得分 \(Int(sub.volAmt))/20 · 资金得分 \(Int(sub.fundFlow))/15 · 换手/量能基于真实日线"
        let secTxt = c.sector.isEmpty ? "板块得分 \(Int(sub.sector))/20" : "所属板块：\(c.sector)（板块得分 \(Int(sub.sector))/20）"
        let techTxt = "形态得分 \(Int(sub.pattern))/15 · 风险扣分 -\(Int(sub.riskDeduct)) · 依据：\(c.scoreDetail.reasons.joined(separator: "、"))"

        let buildLocalFallback: (String, String) -> Top5WatchAIReport = { errMsg, budgetNotice in
            let conc: Top5AIConclusion = isFormal ? .considerBuying : (c.scoreDetail.score >= 72 ? .waitBreakout : .worthWatching)
            return Top5WatchAIReport(
                code: c.code, name: c.name, tradeDate: tradeDate,
                price: c.close, dataTime: dataTime, dataSource: dataSource,
                quantScore: c.scoreDetail.score, marketRank: rank, isFormalPick: isFormal,
                trendSummary: trendTxt, shortTermStrength: strengthTxt,
                volumeCapitalNote: volTxt, sectorNote: secTxt, technicalSummary: techTxt,
                bullReasons: c.scoreDetail.reasons.isEmpty ? ["量价结构尚可"] : c.scoreDetail.reasons,
                bearReasons: c.scoreDetail.riskHints.isEmpty ? ["未达80分正式门槛，需严控买点"] : c.scoreDetail.riskHints,
                mainRisks: c.scoreDetail.riskHints.isEmpty ? ["短线波动及止损风险"] : c.scoreDetail.riskHints,
                aiConclusion: conc,
                worthWatching: true,
                worthBuying: isFormal,
                entryLow: p.entryLow, entryHigh: p.entryHigh, pullbackPrice: p.pullbackPrice,
                breakoutCondition: String(format: "放量有效站稳 %.2f 元", p.breakoutPrice),
                stopLoss: p.stopLoss, takeProfit1: p.takeProfit, takeProfit2: tp2,
                rewardRisk: p.rewardRisk, suggestedQty: qty,
                invalidCondition: p.invalidCondition, holdCycle: "1~5个交易日",
                usedProvider: "本地量化引擎", modelName: "本地规则降级（\(errMsg)）",
                analyzedAt: MimiDatabase.nowString(), fromCache: false,
                didFailover: false, failoverNotice: "", budgetPausedNotice: budgetNotice
            )
        }

        let sysPrompt = """
        你是 A 股短线量化交易顾问。对 Top5 观察股进行独立分析（即使评分低于80分也必须认真分析看多、看空与等待条件，但不得伪装成正式精选，不得修改止损止盈与量化分）。
        请严格输出 JSON：
        {
          "bull_reasons": ["看多理由1", "看多理由2"],
          "bear_reasons": ["看空理由1"],
          "main_risks": ["主要风险1"],
          "ai_conclusion": "值得关注|可以考虑买入|等待回踩|等待突破|暂时持有观察|不建议买入",
          "worth_watching": true,
          "worth_buying": false
        }
        """

        let userPrompt = """
        观察排名：第 \(rank) 名 | 股票：\(c.code) \(c.name) | 现价：\(String(format: "%.2f", c.close)) 元（\(String(format: "%+.2f%%", c.pctChg))）
        量化评分：\(String(format: "%.1f", c.scoreDetail.score)) 分（\(isFormal ? "已达80分正式精选" : "未达80分，属观察股")）
        大盘环境：\(regimeAdvice) | 板块：\(secTxt)
        趋势与技术：\(trendTxt)；\(techTxt)
        交易计划：理想区间 \(String(format: "%.2f~%.2f", p.entryLow, p.entryHigh)) | 回踩 \(String(format: "%.2f", p.pullbackPrice)) | 突破 \(String(format: "%.2f", p.breakoutPrice)) | 止损 \(String(format: "%.2f", p.stopLoss)) | 止盈1 \(String(format: "%.2f", p.takeProfit))
        """

        do {
            let res = try await aiManager.generateJSON(
                systemPrompt: sysPrompt, userPrompt: userPrompt,
                cacheKey: "top5_\(c.code)_\(tradeDate)", forceRefresh: forceRefresh,
                complexity: .standardTop5, allowDeepThinking: false
            )
            let trimmed: String = res.content.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            var cleaned = trimmed
            if let s = cleaned.firstIndex(of: "{"), let e = cleaned.lastIndex(of: "}") {
                cleaned = String(cleaned[s...e])
            }
            guard let data = cleaned.data(using: String.Encoding.utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return buildLocalFallback("JSON解析失败", "")
            }
            let bulls = (obj["bull_reasons"] as? [String]) ?? c.scoreDetail.reasons
            let bears = (obj["bear_reasons"] as? [String]) ?? c.scoreDetail.riskHints
            let risks = (obj["main_risks"] as? [String]) ?? c.scoreDetail.riskHints
            let rawConc = (obj["ai_conclusion"] as? String) ?? ""
            let conc = Top5AIConclusion(rawValue: rawConc) ?? (isFormal ? .considerBuying : .worthWatching)
            let ww = (obj["worth_watching"] as? Bool) ?? true
            let wb = (obj["worth_buying"] as? Bool) ?? (conc == .considerBuying)

            let rep = Top5WatchAIReport(
                code: c.code, name: c.name, tradeDate: tradeDate,
                price: c.close, dataTime: dataTime, dataSource: dataSource,
                quantScore: c.scoreDetail.score, marketRank: rank, isFormalPick: isFormal,
                trendSummary: trendTxt, shortTermStrength: strengthTxt,
                volumeCapitalNote: volTxt, sectorNote: secTxt, technicalSummary: techTxt,
                bullReasons: bulls, bearReasons: bears, mainRisks: risks,
                aiConclusion: conc, worthWatching: ww, worthBuying: wb,
                entryLow: p.entryLow, entryHigh: p.entryHigh, pullbackPrice: p.pullbackPrice,
                breakoutCondition: String(format: "放量有效站稳 %.2f 元", p.breakoutPrice),
                stopLoss: p.stopLoss, takeProfit1: p.takeProfit, takeProfit2: tp2,
                rewardRisk: p.rewardRisk, suggestedQty: qty,
                invalidCondition: p.invalidCondition, holdCycle: "1~5个交易日",
                usedProvider: res.usedProvider.displayName,
                modelName: "\(res.usedModelId) · \(res.thinkingMode.rawValue) · \(res.totalTokens)tok",
                analyzedAt: res.analyzedAt, fromCache: res.fromCache,
                didFailover: res.didFailover, failoverNotice: res.failoverNotice,
                budgetPausedNotice: ""
            )
            saveReport(rep)
            return rep
        } catch let err as AIProviderError {
            if case .budgetExceeded(let msg) = err {
                return buildLocalFallback(msg, msg)
            }
            return buildLocalFallback(err.localizedDescription, "")
        } catch {
            return buildLocalFallback(error.localizedDescription, "")
        }
    }
}
