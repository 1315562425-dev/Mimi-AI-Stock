import Foundation

public struct StockLookupMatch: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let exchangeLabel: String
    public let boardLabel: String
}

public enum SingleStockConclusion: String, Codable, Equatable {
    case worthBuying = "值得买入"
    case waitPullback = "等待回踩"
    case waitBreakout = "等待突破"
    case holdWatch = "持有观察"
    case notRecommended = "不建议买入"
    case insufficientData = "数据不足"
}

public struct AccountPositionSizing: Equatable {
    public let accountLabel: String
    public let totalEquity: Double
    public let availCash: Double
    public let suggestedQty: Int
    public let estimatedAmount: Double
    public let estimatedFees: Double
    public let maxLossOnStop: Double
    public let accountRatioPct: Double
    public let canBuy100Shares: Bool
    public let blockReason: String
}

public struct SingleStockAnalysisResult: Equatable {
    public let code: String
    public let name: String
    public let exchangeLabel: String
    public let boardLabel: String
    public let quote: SpotQuote?
    public let dataSource: String
    public let updatedAt: String
    public let dataStatus: String
    public let isDataNormal: Bool
    public let isSuspended: Bool

    // 量化评分（严格复用 StockScorer，不改权重、不降 80 分门槛）
    public let scoreDetail: StockScoreDetail
    public let passes80Threshold: Bool

    // 买入价格分析（严格基于真实行情与 TradePlanner，数据不足时不编造）
    public let hasReliablePricePlan: Bool
    public let currentPrice: Double
    public let entryLow: Double
    public let entryHigh: Double
    public let pullbackPrice: Double
    public let breakoutPrice: Double
    public let deviationPct: Double
    public let suitableToBuyNow: Bool
    public let pricePlanBasis: String
    public let chaseWarning: String

    // 卖出与风险计划
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let rewardRisk: Double
    public let holdCycle: String
    public let exitConditions: [String]

    // 双账户仓位计算（实盘与模拟严格隔离）
    public let paperSizing: AccountPositionSizing
    public let liveSizing: AccountPositionSizing?

    // 持仓联动
    public let paperHolding: UnifiedHoldingItem?
    public let liveHolding: UnifiedHoldingItem?

    // 最终结论
    public let conclusion: SingleStockConclusion
    public let conclusionReasons: [String]
    public let waitConditions: [String]

    // DeepSeek AI 深度分析（与量化结论分开展示）
    public var aiReport: DeepSeekService.SingleStockAIReport?
}

public struct UserWatchlistItem: Identifiable, Equatable {
    public let id: Int64
    public let code: String
    public let name: String
    public let lastScore: Double
    public let lastConclusion: String
    public let lastAnalyzedAt: String
}

public struct StockAnalysisHistoryRecord: Identifiable, Equatable {
    public let id: Int64
    public let code: String
    public let name: String
    public let analyzedAt: String
    public let tradeDate: String
    public let price: Double
    public let quantScore: Double
    public let entryLow: Double
    public let entryHigh: Double
    public let pullbackPrice: Double
    public let breakoutPrice: Double
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let finalConclusion: String
    public let aiOpinion: String
    public let aiOrigin: String
    public let reasonsSummary: String
    public let dataSource: String
    public let dataStatus: String
}

/// 个股智能分析服务（复用 MarketRepository、StockScorer、TradePlanner、DeepSeekService）
public final class SingleStockAnalyzerService {
    private let db: MimiDatabase

    public init(db: MimiDatabase) {
        self.db = db
    }

    // MARK: - 1. 股票代码识别与交易所判定
    public static func parseStockCode(_ rawInput: String) -> String? {
        let cleaned = rawInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return nil }
        let stripped = cleaned
            .replacingOccurrences(of: "SH", with: "")
            .replacingOccurrences(of: "SZ", with: "")
            .replacingOccurrences(of: "BJ", with: "")
            .replacingOccurrences(of: ".", with: "")
        let digits = stripped.filter(\.isNumber)
        guard digits.count == 6 else { return nil }
        let validPrefixes = ["00", "30", "60", "68", "8", "4", "92"]
        guard validPrefixes.contains(where: { digits.hasPrefix($0) }) else { return nil }
        return MarketRules.normalizeCode(digits)
    }

    public static func exchangeAndBoard(code rawCode: String) -> (exchange: String, board: String) {
        let code = MarketRules.normalizeCode(rawCode)
        let prefix = MarketRules.marketPrefix(code: code)
        let board = MarketRules.boardOf(code: code)
        let exchange: String
        switch prefix {
        case "sh": exchange = "上交所"
        case "bj": exchange = "北交所"
        default: exchange = "深交所"
        }
        let boardLabel: String
        switch board {
        case .main: boardLabel = "\(exchange)主板"
        case .chinext: boardLabel = "创业板"
        case .star: boardLabel = "科创板"
        case .bj: boardLabel = "北交所"
        }
        return (exchange, boardLabel)
    }

    public func searchStocks(query rawQuery: String, limit: Int = 15) -> [StockLookupMatch] {
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }

        var results: [StockLookupMatch] = []
        if let parsedCode = Self.parseStockCode(q) {
            let rows = (try? db.query("SELECT code, name FROM stock_list WHERE code=? LIMIT 1", params: [.text(parsedCode)])) ?? []
            let name = (rows.first?["name"] as? String) ?? parsedCode
            let info = Self.exchangeAndBoard(code: parsedCode)
            results.append(StockLookupMatch(code: parsedCode, name: name, exchangeLabel: info.exchange, boardLabel: info.board))
        }

        let like = "%\(q)%"
        let rows = (try? db.query(
            "SELECT code, name FROM stock_list WHERE code LIKE ? OR name LIKE ? ORDER BY code ASC LIMIT ?",
            params: [.text(like), .text(like), .int(Int64(limit))]
        )) ?? []
        for r in rows {
            guard let c = r["code"] as? String else { continue }
            if results.contains(where: { $0.code == c }) { continue }
            let n = (r["name"] as? String) ?? c
            let info = Self.exchangeAndBoard(code: c)
            results.append(StockLookupMatch(code: c, name: n, exchangeLabel: info.exchange, boardLabel: info.board))
        }
        return Array(results.prefix(limit))
    }

    // MARK: - 2. 个股综合定量评估（严格复用正式算法与 80 分门槛）
    public static func evaluate(
        code rawCode: String,
        name rawName: String,
        quote: SpotQuote?,
        bars: [DailyBar],
        dataSource: String,
        updatedAt: String,
        dataStatus: String,
        paperSummary: PaperAccountSummary?,
        liveInitialCapital: Double?,
        liveAvailableCash: Double?,
        paperHolding: UnifiedHoldingItem?,
        liveHolding: UnifiedHoldingItem?,
        marketAllow: Bool
    ) -> SingleStockAnalysisResult {
        let code = MarketRules.normalizeCode(rawCode)
        let name = rawName.isEmpty ? (quote?.name ?? code) : rawName
        let info = exchangeAndBoard(code: code)

        let validQuote = (quote != nil && (quote?.price ?? 0) > 0)
        let isSuspended = validQuote && ((quote?.volume ?? 1) <= 0)
        let isDataNormal = validQuote && !isSuspended
        let curPrice = validQuote ? quote!.price : (bars.last?.close ?? 0.0)

        let indicators = TechnicalIndicators.compute(bars: bars)
        guard let lastInd = indicators.last, bars.count >= 20, validQuote, !isSuspended else {
            let emptySub = SubScores(trend: 0, volAmt: 0, sector: 0, fundFlow: 0, pattern: 0, riskDeduct: 0)
            let emptyDetail = StockScoreDetail(
                score: 0, hasSignal: false,
                reasons: [], riskHints: ["行情或历史K线数据不足"],
                noBuyReason: isSuspended ? "股票停牌中，无法交易" : "行情或20日K线样本不足，暂不计算可靠交易计划",
                subScores: emptySub,
                scoreDisclaimer: "评分仅代表量价趋势综合质量，不代表上涨概率"
            )
            let emptyPaper = AccountPositionSizing(
                accountLabel: "模拟账户", totalEquity: paperSummary?.totalAssets ?? 10000.0,
                availCash: paperSummary?.cash ?? 10000.0, suggestedQty: 0,
                estimatedAmount: 0, estimatedFees: 0, maxLossOnStop: 0, accountRatioPct: 0,
                canBuy100Shares: false, blockReason: isSuspended ? "股票停牌" : "行情或K线数据不足"
            )
            return SingleStockAnalysisResult(
                code: code, name: name, exchangeLabel: info.exchange, boardLabel: info.board,
                quote: quote, dataSource: dataSource, updatedAt: updatedAt, dataStatus: isSuspended ? "停牌" : dataStatus,
                isDataNormal: false, isSuspended: isSuspended,
                scoreDetail: emptyDetail, passes80Threshold: false,
                hasReliablePricePlan: false, currentPrice: curPrice,
                entryLow: 0, entryHigh: 0, pullbackPrice: 0, breakoutPrice: 0,
                deviationPct: 0, suitableToBuyNow: false,
                pricePlanBasis: "数据不足，无法可靠计算交易区间",
                chaseWarning: "",
                stopLoss: 0, takeProfit1: 0, takeProfit2: 0, rewardRisk: 0,
                holdCycle: "1~5个交易日", exitConditions: ["等待行情与K线数据恢复"],
                paperSizing: emptyPaper, liveSizing: nil,
                paperHolding: paperHolding, liveHolding: liveHolding,
                conclusion: .insufficientData,
                conclusionReasons: [isSuspended ? "当前处于停牌状态" : "缺少有效实时/延迟行情或不足20日历史K线，暂不提供交易价格建议。"],
                waitConditions: ["等待行情恢复且满足至少20个交易日K线后再分析"],
                aiReport: nil
            )
        }

        // 用最新有效行情补充评估（不修改 StockScorer 权重与 TradePlanner 逻辑）
        let scoreDetail = StockScorer.score(indicatorBar: lastInd, minScore: 80.0)
        let passes80 = scoreDetail.score >= 80.0

        let pTotal = paperSummary?.totalAssets ?? 10000.0
        let pCash = paperSummary?.cash ?? 10000.0
        let plan = TradePlanner.buildPlan(indicatorBar: lastInd, totalEquity: pTotal, availCash: pCash)

        let tp1 = plan.takeProfit
        let riskPerShare = max(0.01, curPrice - plan.stopLoss)
        let tp2 = MarketRules.roundPrice(curPrice + riskPerShare * 3.0)

        let devPct: Double
        if curPrice > plan.entryHigh && plan.entryHigh > 0 {
            devPct = ((curPrice - plan.entryHigh) / plan.entryHigh * 10000.0).rounded() / 100.0
        } else if curPrice < plan.entryLow && plan.entryLow > 0 {
            devPct = ((curPrice - plan.entryLow) / plan.entryLow * 10000.0).rounded() / 100.0
        } else {
            devPct = 0.0
        }

        let canBuyRules = MarketRules.canBuy(
            price: curPrice, prevClose: quote!.prevClose,
            volume: quote!.volume, code: code, name: name
        )
        let inZone = (curPrice >= plan.entryLow && curPrice <= plan.entryHigh)
        let tooHigh = curPrice > plan.entryHigh * 1.01 || (quote?.pctChg ?? 0) >= 7.5
        let chaseWarn = tooHigh
            ? String(format: "现价 %.2f 偏离理想区间上限 %.2f 达 %+.2f%%，切勿盲目追高！", curPrice, plan.entryHigh, devPct)
            : ""

        let paperSizing = calcAccountSizing(
            label: "模拟账户", totalEquity: pTotal, availCash: pCash,
            buyPrice: curPrice, stopLoss: plan.stopLoss, canBuyRules: canBuyRules
        )

        let liveSizing: AccountPositionSizing?
        if let lInit = liveInitialCapital, lInit > 0, let lCash = liveAvailableCash {
            liveSizing = calcAccountSizing(
                label: "实盘账户", totalEquity: lInit, availCash: lCash,
                buyPrice: curPrice, stopLoss: plan.stopLoss, canBuyRules: canBuyRules
            )
        } else {
            liveSizing = nil
        }

        let hasAnyHolding = (paperHolding != nil || liveHolding != nil)
        let suitableNow = passes80 && marketAllow && canBuyRules && inZone && paperSizing.canBuy100Shares

        let conclusion: SingleStockConclusion
        var cReasons: [String] = []
        var waits: [String] = []

        if hasAnyHolding && !passes80 {
            conclusion = .holdWatch
            cReasons.append("当前已有持仓（未达80分新开仓门槛），按持仓止损止盈纪律跟踪。")
            waits.append("关注止损位 \(String(format: "%.2f", plan.stopLoss)) 与第一止盈位 \(String(format: "%.2f", tp1))")
        } else if !canBuyRules {
            conclusion = .notRecommended
            cReasons.append("受涨停/停牌或交易规则限制，当前禁止买入。")
            waits.append("等待开板或复牌且量价恢复正常")
        } else if passes80 && marketAllow && inZone && paperSizing.canBuy100Shares {
            conclusion = .worthBuying
            cReasons.append("量化评分 \(String(format: "%.1f", scoreDetail.score)) 分（≥80分正式精选门槛），现价处于理想区间且风险收益比 \(String(format: "%.1f", plan.rewardRisk)):1 达标。")
        } else if passes80 && tooHigh {
            conclusion = .waitPullback
            cReasons.append("量化评分 \(String(format: "%.1f", scoreDetail.score)) 分达标，但现价已高于理想区间（偏离 \(String(format: "%+.2f%%", devPct))），不宜追高。")
            waits.append(String(format: "等待回踩 %.2f ~ %.2f 区间企稳再介入", plan.pullbackPrice, plan.entryHigh))
        } else if scoreDetail.score >= 70.0 {
            conclusion = .waitBreakout
            cReasons.append("量化评分 \(String(format: "%.1f", scoreDetail.score)) 分（接近但未达80分正式门槛），需等待放量突破确认。")
            waits.append(String(format: "等待放量有效站稳突破触发价 %.2f 元", plan.breakoutPrice))
        } else if hasAnyHolding {
            conclusion = .holdWatch
            cReasons.append("当前已有持仓，严格遵守止损 \(String(format: "%.2f", plan.stopLoss)) 元。")
        } else {
            conclusion = .notRecommended
            cReasons.append(scoreDetail.noBuyReason.isEmpty ? "量化评分 \(String(format: "%.1f", scoreDetail.score)) 分未达到80分门槛，趋势或风险收益比不满足要求。" : scoreDetail.noBuyReason)
            waits.append("等待趋势转强且量化评分达到 80 分以上")
        }

        if !marketAllow {
            cReasons.append("当前大盘环境风控偏紧，控制新开仓频率。")
        }
        if !paperSizing.canBuy100Shares {
            cReasons.append("模拟账户 2% 风控或可用资金不足买入 100 股：\(paperSizing.blockReason)")
        }

        let basis = String(format: "基于近20日K线与ATR(14)=%.3f计算：回踩参考 %.2f，理想上限 %.2f，突破触发 %.2f", plan.atr14, plan.pullbackPrice, plan.entryHigh, plan.breakoutPrice)
        let exits = [
            String(format: "收盘或盘中有效跌破止损价 %.2f 元（最大止损幅 %.1f%%）", plan.stopLoss, plan.stopPct),
            "大盘环境转弱或板块明显退潮",
            "持有满 1~5 个交易日未按预期走出强势"
        ]

        return SingleStockAnalysisResult(
            code: code, name: name, exchangeLabel: info.exchange, boardLabel: info.board,
            quote: quote, dataSource: dataSource, updatedAt: updatedAt, dataStatus: dataStatus,
            isDataNormal: isDataNormal, isSuspended: isSuspended,
            scoreDetail: scoreDetail, passes80Threshold: passes80,
            hasReliablePricePlan: true, currentPrice: curPrice,
            entryLow: plan.entryLow, entryHigh: plan.entryHigh,
            pullbackPrice: plan.pullbackPrice, breakoutPrice: plan.breakoutPrice,
            deviationPct: devPct, suitableToBuyNow: suitableNow,
            pricePlanBasis: basis, chaseWarning: chaseWarn,
            stopLoss: plan.stopLoss, takeProfit1: tp1, takeProfit2: tp2,
            rewardRisk: plan.rewardRisk, holdCycle: "1~5个交易日",
            exitConditions: exits,
            paperSizing: paperSizing, liveSizing: liveSizing,
            paperHolding: paperHolding, liveHolding: liveHolding,
            conclusion: conclusion, conclusionReasons: cReasons, waitConditions: waits,
            aiReport: nil
        )
    }

    private static func calcAccountSizing(
        label: String, totalEquity: Double, availCash: Double,
        buyPrice: Double, stopLoss: Double, canBuyRules: Bool
    ) -> AccountPositionSizing {
        guard canBuyRules, buyPrice > 0, stopLoss > 0, buyPrice > stopLoss else {
            return AccountPositionSizing(
                accountLabel: label, totalEquity: totalEquity, availCash: availCash,
                suggestedQty: 0, estimatedAmount: 0, estimatedFees: 0,
                maxLossOnStop: 0, accountRatioPct: 0, canBuy100Shares: false,
                blockReason: !canBuyRules ? "涨停/停牌不可买入" : "价格参数异常"
            )
        }
        let fees = FeeConfig()
        let qty = TradePlanner.calcPositionSize(
            totalEquity: totalEquity, availCash: availCash,
            buyPrice: buyPrice, stopLoss: stopLoss,
            account: AccountRiskConfig(initialCapital: totalEquity), fees: fees
        )
        guard qty >= 100 else {
            return AccountPositionSizing(
                accountLabel: label, totalEquity: totalEquity, availCash: availCash,
                suggestedQty: 0, estimatedAmount: 0, estimatedFees: 0,
                maxLossOnStop: 0, accountRatioPct: 0, canBuy100Shares: false,
                blockReason: "单手100股所需资金(\(String(format: "%.0f", buyPrice * 100)))或风险超过2%上限"
            )
        }
        let amt = MarketRules.roundPrice(Double(qty) * buyPrice)
        let buyFee = TradePlanner.calcBuyFee(amount: amt, fees: fees)
        let (sellFee, sellTax) = TradePlanner.calcSellCosts(amount: Double(qty) * stopLoss, fees: fees)
        let totalFees = MarketRules.roundPrice(buyFee + sellFee + sellTax)
        let maxLoss = MarketRules.roundPrice(Double(qty) * (buyPrice - stopLoss) + totalFees + amt * fees.slippage)
        let ratio = totalEquity > 0 ? ((amt / totalEquity * 10000.0).rounded() / 100.0) : 0.0
        return AccountPositionSizing(
            accountLabel: label, totalEquity: totalEquity, availCash: availCash,
            suggestedQty: qty, estimatedAmount: amt, estimatedFees: totalFees,
            maxLossOnStop: maxLoss, accountRatioPct: ratio, canBuy100Shares: true,
            blockReason: ""
        )
    }

    // MARK: - 3. 自选股管理
    public func addToWatchlist(code rawCode: String, name: String, score: Double = 0, conclusion: String = "", analyzedAt: String = "") {
        let code = MarketRules.normalizeCode(rawCode)
        let ts = MimiDatabase.nowString()
        try? db.execute(
            """
            INSERT INTO user_watchlist(code,name,last_score,last_conclusion,last_analyzed_at,created_at,updated_at)
            VALUES(?,?,?,?,?,?,?)
            ON CONFLICT(code) DO UPDATE SET
                name=excluded.name,
                last_score=CASE WHEN excluded.last_score > 0 THEN excluded.last_score ELSE user_watchlist.last_score END,
                last_conclusion=CASE WHEN excluded.last_conclusion != '' THEN excluded.last_conclusion ELSE user_watchlist.last_conclusion END,
                last_analyzed_at=CASE WHEN excluded.last_analyzed_at != '' THEN excluded.last_analyzed_at ELSE user_watchlist.last_analyzed_at END,
                updated_at=excluded.updated_at
            """,
            params: [.text(code), .text(name.isEmpty ? code : name), .double(score), .text(conclusion), .text(analyzedAt), .text(ts), .text(ts)]
        )
    }

    public func removeFromWatchlist(code rawCode: String) {
        let code = MarketRules.normalizeCode(rawCode)
        try? db.execute("DELETE FROM user_watchlist WHERE code=?", params: [.text(code)])
    }

    public func isInWatchlist(code rawCode: String) -> Bool {
        let code = MarketRules.normalizeCode(rawCode)
        let rows = (try? db.query("SELECT 1 FROM user_watchlist WHERE code=? LIMIT 1", params: [.text(code)])) ?? []
        return !rows.isEmpty
    }

    public func listWatchlist() -> [UserWatchlistItem] {
        let rows = (try? db.query("SELECT * FROM user_watchlist ORDER BY updated_at DESC, id DESC")) ?? []
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64, let code = r["code"] as? String else { return nil }
            return UserWatchlistItem(
                id: id, code: code, name: (r["name"] as? String) ?? code,
                lastScore: (r["last_score"] as? Double) ?? 0.0,
                lastConclusion: (r["last_conclusion"] as? String) ?? "",
                lastAnalyzedAt: (r["last_analyzed_at"] as? String) ?? ""
            )
        }
    }

    // MARK: - 4. 历史分析记录保存与读取
    public func saveAnalysisHistory(_ res: SingleStockAnalysisResult, tradeDate: String) {
        let now = MimiDatabase.nowString()
        let aiOp = res.aiReport?.finalOpinion ?? ""
        let aiOrg = res.aiReport?.origin.rawValue ?? "仅量化"
        let rSum = res.conclusionReasons.joined(separator: "；")
        try? db.execute(
            """
            INSERT INTO stock_analysis_history(
                code,name,analyzed_at,trade_date,price,quant_score,
                entry_low,entry_high,pullback_price,breakout_price,
                stop_loss,take_profit_1,take_profit_2,
                final_conclusion,ai_opinion,ai_origin,reasons_summary,data_source,data_status
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            params: [
                .text(res.code), .text(res.name), .text(now), .text(tradeDate),
                .double(res.currentPrice), .double(res.scoreDetail.score),
                .double(res.entryLow), .double(res.entryHigh), .double(res.pullbackPrice), .double(res.breakoutPrice),
                .double(res.stopLoss), .double(res.takeProfit1), .double(res.takeProfit2),
                .text(res.conclusion.rawValue), .text(aiOp), .text(aiOrg),
                .text(rSum), .text(res.dataSource), .text(res.dataStatus)
            ]
        )
        if isInWatchlist(code: res.code) {
            addToWatchlist(code: res.code, name: res.name, score: res.scoreDetail.score, conclusion: res.conclusion.rawValue, analyzedAt: now)
        }
    }

    public func listAnalysisHistory(code: String? = nil, limit: Int = 30) -> [StockAnalysisHistoryRecord] {
        let rows: [[String: Any]]
        if let c = code {
            rows = (try? db.query("SELECT * FROM stock_analysis_history WHERE code=? ORDER BY id DESC LIMIT ?", params: [.text(MarketRules.normalizeCode(c)), .int(Int64(limit))])) ?? []
        } else {
            rows = (try? db.query("SELECT * FROM stock_analysis_history ORDER BY id DESC LIMIT ?", params: [.int(Int64(limit))])) ?? []
        }
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64, let c = r["code"] as? String else { return nil }
            return StockAnalysisHistoryRecord(
                id: id, code: c, name: (r["name"] as? String) ?? c,
                analyzedAt: (r["analyzed_at"] as? String) ?? "",
                tradeDate: (r["trade_date"] as? String) ?? "",
                price: (r["price"] as? Double) ?? 0.0,
                quantScore: (r["quant_score"] as? Double) ?? 0.0,
                entryLow: (r["entry_low"] as? Double) ?? 0.0,
                entryHigh: (r["entry_high"] as? Double) ?? 0.0,
                pullbackPrice: (r["pullback_price"] as? Double) ?? 0.0,
                breakoutPrice: (r["breakout_price"] as? Double) ?? 0.0,
                stopLoss: (r["stop_loss"] as? Double) ?? 0.0,
                takeProfit1: (r["take_profit_1"] as? Double) ?? 0.0,
                takeProfit2: (r["take_profit_2"] as? Double) ?? 0.0,
                finalConclusion: (r["final_conclusion"] as? String) ?? "",
                aiOpinion: (r["ai_opinion"] as? String) ?? "",
                aiOrigin: (r["ai_origin"] as? String) ?? "",
                reasonsSummary: (r["reasons_summary"] as? String) ?? "",
                dataSource: (r["data_source"] as? String) ?? "",
                dataStatus: (r["data_status"] as? String) ?? ""
            )
        }
    }
}
