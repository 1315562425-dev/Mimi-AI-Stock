import Foundation

public enum BuyConditionStatus: String, Codable, Equatable {
    case waiting = "等待买入"
    case ready = "可以买入"
    case forbidden = "禁止买入"
    case missed = "已过买点"
}

public struct SmartTradePlan: Equatable {
    public let code: String
    public let name: String
    public let currentPrice: Double
    public let pctChg: Double
    public let dataTime: String
    public let dataStatus: String
    public let quantScore: Double
    public let subScores: SubScores

    // 计划价格与风险收益
    public let entryLow: Double
    public let entryHigh: Double
    public let breakoutPrice: Double
    public let gapToPlanPct: Double
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let rewardRisk: Double
    public let holdCycle: String

    // 仓位与费用（严格 10000 元 / 2% 风险 = 200 元含费用滑点）
    public let suggestedQty: Int
    public let capitalRequired: Double
    public let estimatedTotalFees: Double
    public let maxLossAmount: Double
    public let canAfford100Shares: Bool

    // 状态与理由（数据支持 vs AI 解释严格分离）
    public let status: BuyConditionStatus
    public let dataSupportedReasons: [String]
    public let aiExplanation: String
    public let cannotBuyReasons: [String]
}

public enum SmartTradePlanBuilder {

    public static func build(
        candidate: SelectedCandidate,
        watchlistItem: WatchlistItem? = nil,
        aiAnalysis: DeepSeekStockAnalysis? = nil,
        availCash: Double = 10000.0,
        totalEquity: Double = 10000.0,
        marketAllow: Bool = true,
        isDataFresh: Bool = true,
        dataTime: String = "",
        dataStatus: String = "延迟",
        isSuspended: Bool = false,
        isLimitUp: Bool = false,
        isLimitDown: Bool = false,
        fees: FeeConfig = FeeConfig()
    ) -> SmartTradePlan {
        let p = candidate.tradePlan
        let cur = candidate.close
        let tp1 = p.takeProfit
        let riskPerShare = max(0.01, cur - p.stopLoss)
        let tp2 = MarketRules.roundPrice(cur + riskPerShare * 3.0)
        let gapPct = p.entryHigh > 0 ? ((cur - p.entryHigh) / p.entryHigh * 10000.0).rounded() / 100.0 : 0.0

        // 2% 单笔风险预算（默认 200 元），扣除预计买卖费用与滑点后再算 100 股整手
        let maxRiskBudget = totalEquity * 0.02
        var qty = TradePlanner.calcPositionSize(
            totalEquity: totalEquity,
            availCash: availCash,
            buyPrice: cur,
            stopLoss: p.stopLoss,
            account: AccountRiskConfig(initialCapital: totalEquity),
            fees: fees
        )

        var estFees = 0.0
        var maxLossTotal = 0.0
        if qty >= 100 {
            let buyAmt = Double(qty) * cur
            let buyFee = TradePlanner.calcBuyFee(amount: buyAmt, fees: fees)
            let sellAmt = Double(qty) * p.stopLoss
            let (sellFee, sellTax) = TradePlanner.calcSellCosts(amount: sellAmt, fees: fees)
            let slipCost = buyAmt * fees.slippage
            estFees = MarketRules.roundPrice(buyFee + sellFee + sellTax)
            maxLossTotal = MarketRules.roundPrice(Double(qty) * riskPerShare + estFees + slipCost)

            while qty >= 100 && (maxLossTotal > maxRiskBudget || (buyAmt + buyFee) > availCash) {
                qty -= 100
                if qty < 100 { break }
                let bAmt = Double(qty) * cur
                let bFee = TradePlanner.calcBuyFee(amount: bAmt, fees: fees)
                let sAmt = Double(qty) * p.stopLoss
                let (sFee, sTax) = TradePlanner.calcSellCosts(amount: sAmt, fees: fees)
                estFees = MarketRules.roundPrice(bFee + sFee + sTax)
                maxLossTotal = MarketRules.roundPrice(Double(qty) * riskPerShare + estFees + bAmt * fees.slippage)
            }
        }
        if qty < 100 {
            qty = 0
            estFees = 0.0
            maxLossTotal = 0.0
        }
        let capitalReq = MarketRules.roundPrice(Double(qty) * cur)

        // 数据支持理由（6维量化拆解）
        let sub = candidate.scoreDetail.subScores
        var dataReasons: [String] = [
            String(format: "趋势 %.0f/25 · 量价 %.0f/20 · 板块 %.0f/20", sub.trend, sub.volAmt, sub.sector),
            String(format: "资金 %.0f/15 · 形态 %.0f/15 · 风险扣 -%.0f", sub.fundFlow, sub.pattern, sub.riskDeduct)
        ]
        if !candidate.scoreDetail.reasons.isEmpty {
            dataReasons.append("量化依据：" + candidate.scoreDetail.reasons.joined(separator: "、"))
        }
        if !candidate.scoreDetail.riskHints.isEmpty {
            dataReasons.append("量化风险：" + candidate.scoreDetail.riskHints.joined(separator: "、"))
        }

        // 不适合买入的原因校验
        var cannotReasons: [String] = []
        if !isDataFresh { cannotReasons.append("行情数据过期或缺失，无法确认实时买点") }
        if !marketAllow { cannotReasons.append("大盘环境偏弱，不建议新开仓") }
        if isSuspended { cannotReasons.append("股票停牌中，受交易规则限制") }
        if isLimitUp { cannotReasons.append("当前涨停，禁止追高打板") }
        if isLimitDown { cannotReasons.append("当前跌停，流动性与风险受限") }
        if candidate.scoreDetail.score < 80.0 {
            cannotReasons.append(String(format: "量化评分 %.1f 分低于 80 分正式精选门槛", candidate.scoreDetail.score))
        }
        if p.rewardRisk < 1.5 {
            cannotReasons.append(String(format: "风险收益比 %.2f:1 低于 1.5:1", p.rewardRisk))
        }
        if sub.volAmt < 8.0 {
            cannotReasons.append("成交量能不足或换手异常")
        }
        if sub.sector < 8.0 {
            cannotReasons.append("所属板块热度偏弱")
        }
        if cur > p.entryHigh * 1.03 {
            cannotReasons.append(String(format: "现价 %.2f 高于买入上沿 %.2f 超 3%%，已偏离合理区间", cur, p.entryHigh))
        }
        if cur <= p.stopLoss {
            cannotReasons.append(String(format: "现价 %.2f 已跌破止损线 %.2f", cur, p.stopLoss))
        }
        if qty < 100 {
            cannotReasons.append("按 2% 单笔风控(200元含费用)或可用资金无法买入 100 股，不建议交易")
        }

        let status: BuyConditionStatus
        if !marketAllow || isSuspended || isLimitDown || cur <= p.stopLoss || candidate.scoreDetail.score < 80.0 || p.rewardRisk < 1.5 || !isDataFresh {
            status = .forbidden
        } else if cur > p.entryHigh * 1.03 || isLimitUp {
            status = .missed
        } else if cur >= p.entryLow && cur <= p.entryHigh && qty >= 100 {
            status = .ready
        } else {
            status = .waiting
        }

        let aiExp: String
        if let ai = aiAnalysis {
            aiExp = "[\(ai.origin.rawValue) · \(ai.modelName)] \(ai.decision)(\(ai.alignment))：\(ai.summary)"
        } else {
            aiExp = "尚未调用 DeepSeek 解释（量化交易计划独立有效）"
        }

        return SmartTradePlan(
            code: candidate.code,
            name: candidate.name,
            currentPrice: cur,
            pctChg: candidate.pctChg,
            dataTime: dataTime.isEmpty ? candidate.tradeDate : dataTime,
            dataStatus: dataStatus,
            quantScore: candidate.scoreDetail.score,
            subScores: sub,
            entryLow: p.entryLow,
            entryHigh: p.entryHigh,
            breakoutPrice: p.breakoutPrice,
            gapToPlanPct: gapPct,
            stopLoss: p.stopLoss,
            takeProfit1: tp1,
            takeProfit2: tp2,
            rewardRisk: p.rewardRisk,
            holdCycle: "1~5 个交易日",
            suggestedQty: qty,
            capitalRequired: capitalReq,
            estimatedTotalFees: estFees,
            maxLossAmount: maxLossTotal,
            canAfford100Shares: qty >= 100,
            status: status,
            dataSupportedReasons: dataReasons,
            aiExplanation: aiExp,
            cannotBuyReasons: cannotReasons
        )
    }
}
