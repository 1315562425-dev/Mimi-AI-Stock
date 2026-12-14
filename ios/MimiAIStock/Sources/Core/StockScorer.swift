import Foundation

public struct SubScores: Codable, Equatable {
    public let trend: Double
    public let volAmt: Double
    public let sector: Double
    public let fundFlow: Double
    public let pattern: Double
    public let riskDeduct: Double
}

public struct StockScoreDetail: Codable, Equatable {
    public let score: Double
    public let hasSignal: Bool
    public let reasons: [String]
    public let riskHints: [String]
    public let noBuyReason: String
    public let subScores: SubScores
    /// 明确声明：评分仅代表量价趋势综合质量，不代表上涨概率
    public let scoreDisclaimer: String
}

/// 正式选股评分引擎（严格对应 strategies/screener.py::score_latest_bar_detail）
/// 权重：趋势 25% + 量价 20% + 板块 20% + 资金 15% + 技术形态 15% - 风险扣分 5%(基准)
public enum StockScorer {
    public static let defaultMinScore: Double = 60.0

    public static func score(
        indicatorBar row: IndicatorBar,
        sectorRank: Int? = nil,
        lhbNetBuy: Double = 0.0,
        sectorInflowRank: Int? = nil,
        minScore: Double = defaultMinScore
    ) -> StockScoreDetail {
        var reasons: [String] = []
        var riskHints: [String] = []

        let close = row.bar.close
        let high = row.bar.high
        let low = row.bar.low
        let amount = row.bar.amount
        let turnover = row.bar.turnover
        let volRatio = row.volRatio5
        let pct = row.pct

        guard close > 0, let ma20 = row.ma20, ma20.isFinite else {
            return StockScoreDetail(
                score: 0.0,
                hasSignal: false,
                reasons: ["历史数据不足20日"],
                riskHints: ["K线样本不足"],
                noBuyReason: "历史K线不足20日，无法验证趋势",
                subScores: SubScores(trend: 0, volAmt: 0, sector: 0, fundFlow: 0, pattern: 0, riskDeduct: 0),
                scoreDisclaimer: "评分仅代表量价趋势综合质量，不代表上涨概率"
            )
        }

        // 1. 趋势强度 (25%)
        var trend = 0.0
        if let ma5 = row.ma5, let ma10 = row.ma10 {
            if close > ma5 && ma5 > ma10 && ma10 > ma20 {
                trend += 15.0
                reasons.append("短中期均线多头排列")
            } else if close > ma20 && ma5 > ma20 {
                trend += 9.0
                reasons.append("站稳20日均线")
            }
        }
        if let slope = row.ma20Slope, slope > 0 {
            trend += 5.0
        }
        if let ma60 = row.ma60, close > ma60 {
            trend += 5.0
            reasons.append("站上60日线")
        }

        // 2. 成交量及成交额 (20%)
        var volAmt = 0.0
        if let vr = volRatio {
            if vr >= 1.3 && vr <= 4.0 {
                volAmt += 10.0
                reasons.append(String(format: "放量%.1f倍", vr))
            } else if vr >= 1.05 && vr < 1.3 {
                volAmt += 5.0
            }
        }
        if amount >= 5e8 {
            volAmt += 5.0
        } else if amount >= 1.5e8 {
            volAmt += 3.0
        }
        if let to = turnover, to.isFinite {
            if to >= 3.0 && to <= 18.0 {
                volAmt += 5.0
                reasons.append(String(format: "换手率%.1f%%适中", to))
            } else if (to >= 1.5 && to < 3.0) || (to > 18.0 && to <= 25.0) {
                volAmt += 2.5
            }
        } else {
            volAmt += 2.5
        }

        // 3. 板块热度 (20%)
        var sectorPts = 0.0
        if let rank = sectorRank {
            if rank <= 3 {
                sectorPts = 20.0
                reasons.append("所属行业热度第\(rank)")
            } else if rank <= 10 {
                sectorPts = 14.0
                reasons.append("所属行业前10(第\(rank))")
            } else if rank <= 20 {
                sectorPts = 8.0
            }
        } else {
            sectorPts = 8.0
        }

        // 4. 资金流向 (15%)
        var fundPts = 0.0
        if lhbNetBuy > 0 {
            fundPts += 8.0
            reasons.append("龙虎榜净买入")
        }
        if let inflowRank = sectorInflowRank, inflowRank <= 10 {
            fundPts += 7.0
            reasons.append("板块资金净流入前10")
        } else if let vr = volRatio, vr >= 1.2, (pct == nil || pct! > 0) {
            fundPts += 7.0
        }

        // 5. 技术形态 (15%)
        var pattern = 0.0
        if let h20 = row.high20Prev, h20 > 0 {
            if close >= h20 {
                pattern += 6.0
                reasons.append("突破前20日高点")
            } else if close >= h20 * 0.97 {
                pattern += 3.0
            }
        }
        if let dif = row.dif, let dea = row.dea, let macdV = row.macd,
           dif > dea && macdV > 0 {
            pattern += 5.0
            reasons.append("MACD多头")
        }
        if let rsi14 = row.rsi14, rsi14 >= 52.0 && rsi14 <= 75.0 {
            pattern += 4.0
            reasons.append(String(format: "RSI=%.0f强势", rsi14))
        }

        // 6. 风险扣分 (5% 基准，极端情况可叠加)
        var deduct = 0.0
        if let ret5 = row.ret5, ret5 > 0.22 {
            deduct += 3.0
            riskHints.append(String(format: "近5日涨幅%.1f%%偏高，谨防追高", ret5 * 100.0))
        }
        if let rsi14 = row.rsi14, rsi14 > 80.0 {
            deduct += 2.0
            riskHints.append(String(format: "RSI14=%.0f超买", rsi14))
        }
        if high > low, let cp = row.closePos, cp < 0.45 {
            deduct += 2.0
            riskHints.append("上影线偏长，存在冲高回落分歧")
        }

        let raw = trend + volAmt + sectorPts + fundPts + pattern - deduct
        let clamped = max(0.0, min(100.0, raw))
        let score = (clamped * 10.0).rounded() / 10.0

        let ma5Ok = row.ma5.map { close >= $0 * 0.985 } ?? true
        let trendOk = (close > ma20) && ma5Ok
        let hasSignal = (score >= minScore) && trendOk

        var noBuy: [String] = []
        if score < minScore {
            noBuy.append("评分\(score)低于门槛\(minScore)")
        }
        if !trendOk {
            noBuy.append("未站稳均线支撑")
        }
        if !riskHints.isEmpty {
            noBuy.append(contentsOf: riskHints)
        }

        return StockScoreDetail(
            score: score,
            hasSignal: hasSignal,
            reasons: reasons,
            riskHints: riskHints,
            noBuyReason: hasSignal ? "" : noBuy.joined(separator: "；"),
            subScores: SubScores(
                trend: (trend * 10.0).rounded() / 10.0,
                volAmt: (volAmt * 10.0).rounded() / 10.0,
                sector: (sectorPts * 10.0).rounded() / 10.0,
                fundFlow: (fundPts * 10.0).rounded() / 10.0,
                pattern: (pattern * 10.0).rounded() / 10.0,
                riskDeduct: (deduct * 10.0).rounded() / 10.0
            ),
            scoreDisclaimer: "评分仅代表量价趋势综合质量，不代表上涨概率"
        )
    }

    /// 8维度可解释量化评分明细（初始权重：15+15+15+15+10+10+10+10=100）
    public static func buildDetailedReport(
        detail: StockScoreDetail,
        hasFundFlowData: Bool,
        isDataExpired: Bool,
        barsCount: Int,
        previousScore: Double? = nil,
        hardVetoReasons: [String] = []
    ) -> QuantScoreReport {
        let sub = detail.subScores
        // 按比例映射到 8 维度标准满分，严禁在资金数据缺失时编造资金分
        let trend15 = min(15.0, max(0.0, sub.trend / 35.0 * 15.0))
        let vol15 = min(15.0, max(0.0, sub.volAmt / 25.0 * 15.0))
        let pattern15 = min(15.0, max(0.0, sub.pattern / 25.0 * 15.0))
        let sector15 = min(15.0, max(0.0, sub.sector / 10.0 * 15.0))
        let momentum10 = min(10.0, max(0.0, (sub.trend * 0.4 + sub.volAmt * 0.4) / 24.0 * 10.0))
        let fund10 = hasFundFlowData ? min(10.0, max(0.0, sub.fundFlow / 10.0 * 10.0)) : 0.0
        let entry10 = detail.hasSignal ? min(10.0, max(0.0, 10.0 - sub.riskDeduct * 0.5)) : 3.0
        let data10: Double = isDataExpired ? 3.0 : (barsCount >= 60 ? 10.0 : (barsCount >= 25 ? 7.0 : 2.0))

        let dims: [QuantDimensionScore] = [
            QuantDimensionScore(
                name: "趋势结构", score: trend15, maxScore: 15,
                basis: "均线排列与趋势方向",
                deductions: trend15 < 10 ? ["均线支撑或趋势强度不足"] : []
            ),
            QuantDimensionScore(
                name: "量价配合", score: vol15, maxScore: 15,
                basis: "成交额与量比协同",
                deductions: vol15 < 10 ? ["量能放大不足或放量滞涨"] : []
            ),
            QuantDimensionScore(
                name: "技术形态", score: pattern15, maxScore: 15,
                basis: "突破/回踩/形态完整度",
                deductions: pattern15 < 10 ? ["形态突破尚未完全确认"] : []
            ),
            QuantDimensionScore(
                name: "板块强度", score: sector15, maxScore: 15,
                basis: "所属行业或概念热度排名",
                deductions: sub.sector <= 0 ? ["所属板块未进入热点前列"] : [],
                missingData: sub.sector <= 0 ? ["板块映射或热度排名偏弱/未映射"] : []
            ),
            QuantDimensionScore(
                name: "短线动能", score: momentum10, maxScore: 10,
                basis: "近期动量与换手活跃度",
                deductions: momentum10 < 6 ? ["短线动能偏弱"] : []
            ),
            QuantDimensionScore(
                name: "资金数据", score: fund10, maxScore: 10,
                basis: hasFundFlowData ? "主力净流入与大单占比" : "未接入实时资金流向数据源",
                deductions: [],
                missingData: hasFundFlowData ? [] : ["资金流向数据未接入（不编造资金分）"]
            ),
            QuantDimensionScore(
                name: "买点质量", score: entry10, maxScore: 10,
                basis: detail.hasSignal ? "满足策略买点与风控条件" : "尚未触发有效买点信号",
                deductions: detail.riskHints
            ),
            QuantDimensionScore(
                name: "数据质量", score: data10, maxScore: 10,
                basis: isDataExpired ? "行情数据已过期" : "日线样本 \(barsCount) 日",
                deductions: isDataExpired ? ["行情时效性不足"] : (barsCount < 60 ? ["历史K线不足60日"] : []),
                missingData: barsCount < 25 ? ["历史K线不足25日"] : []
            )
        ]

        return QuantScoreReport(
            totalScore: detail.score,
            dimensions: dims,
            previousScore: previousScore,
            riskDeduction: sub.riskDeduct,
            hardVetoReasons: hardVetoReasons
        )
    }
}
