import Foundation

public struct HorizonReturnStats: Equatable {
    public let horizonLabel: String
    public let sampleCount: Int
    public let winRatePct: Double
    public let avgGrossRetPct: Double
    public let avgNetRetPct: Double
    public let avgWinPct: Double
    public let avgLossPct: Double
    public let profitFactor: Double
    public let maxDrawdownPct: Double
    public let maxConsecLosses: Int
    public let sampleWarning: String
}

public struct ScoreBucketStats: Identifiable, Equatable {
    public var id: String { bucketLabel }
    public let bucketLabel: String
    public let sampleCount: Int
    public let winRatePct: Double
    public let avgNetRetPct: Double
}

public struct StrategyStyleStats: Identifiable, Equatable {
    public var id: String { styleName }
    public let styleName: String
    public let sampleCount: Int
    public let winRatePct: Double
    public let avgNetRetPct: Double
}

public struct CombatEvaluationReport: Equatable {
    public let horizon1d: HorizonReturnStats
    public let horizon3d: HorizonReturnStats
    public let horizon5d: HorizonReturnStats
    public let scoreBuckets: [ScoreBucketStats]
    public let strategyStyles: [StrategyStyleStats]
    public let cumulativeNetCurve: [Double]
}

/// 阶段三：策略实战评估中心（严格防止数据造假、未结算不统计、无未来数据、与模拟成交严格分离）
public enum CombatEvaluator {
    public static let bilateralCostPct: Double = 0.25

    public static func evaluate(signals: [SignalHistoryRecord]) -> CombatEvaluationReport {
        // 仅允许已真实追踪结算的记录参与对应周期统计（未到观察期限不提前结算）
        let settled = signals.filter { $0.trackStatus == "completed" || $0.trackStatus == "partial" }

        let h1 = computeHorizon(label: "T+1", values: settled.compactMap { $0.ret1d })
        let h3 = computeHorizon(label: "T+3", values: settled.compactMap { $0.ret3d })
        let h5 = computeHorizon(label: "T+5", values: settled.compactMap { $0.ret5d })

        // 评分区间对比：80~84 / 85~89 / 90+
        let bucketDefs: [(String, (Double) -> Bool)] = [
            ("80～84分", { $0 >= 80.0 && $0 < 85.0 }),
            ("85～89分", { $0 >= 85.0 && $0 < 90.0 }),
            ("90分及以上", { $0 >= 90.0 })
        ]
        let buckets = bucketDefs.map { label, pred -> ScoreBucketStats in
            let rets = settled.filter { pred($0.score) }.compactMap { $0.ret5d ?? $0.ret3d ?? $0.ret1d }
            return ScoreBucketStats(
                bucketLabel: label,
                sampleCount: rets.count,
                winRatePct: winRate(rets.map { $0 - bilateralCostPct }),
                avgNetRetPct: avg(rets.map { $0 - bilateralCostPct })
            )
        }

        // 不同策略风格对比：趋势型 / 放量突破型 / 回踩确认型 / 板块强势型
        let styleNames = ["趋势型", "放量突破型", "回踩确认型", "板块强势型"]
        let styles = styleNames.map { style -> StrategyStyleStats in
            let matching = settled.filter { classifyStyle($0.reason) == style }
            let rets = matching.compactMap { $0.ret5d ?? $0.ret3d ?? $0.ret1d }.map { $0 - bilateralCostPct }
            return StrategyStyleStats(
                styleName: style,
                sampleCount: rets.count,
                winRatePct: winRate(rets),
                avgNetRetPct: avg(rets)
            )
        }

        // 累计净收益曲线（按时间正序）
        let chronological = settled.reversed()
        var eq = 1.0
        var curve: [Double] = []
        for s in chronological {
            if let r = (s.ret5d ?? s.ret3d ?? s.ret1d) {
                eq *= (1.0 + (r - bilateralCostPct) / 100.0)
                curve.append(((eq - 1.0) * 10000.0).rounded() / 100.0)
            }
        }

        return CombatEvaluationReport(
            horizon1d: h1,
            horizon3d: h3,
            horizon5d: h5,
            scoreBuckets: buckets,
            strategyStyles: styles,
            cumulativeNetCurve: curve
        )
    }

    public static func classifyStyle(_ reason: String) -> String {
        if reason.contains("放量") || reason.contains("突破") { return "放量突破型" }
        if reason.contains("回踩") || reason.contains("支撑") { return "回踩确认型" }
        if reason.contains("板块") || reason.contains("行业") { return "板块强势型" }
        return "趋势型"
    }

    private static func computeHorizon(label: String, values: [Double]) -> HorizonReturnStats {
        let net = values.map { $0 - bilateralCostPct }
        let wins = net.filter { $0 > 0 }
        let losses = net.filter { $0 <= 0 }
        let avgW = wins.isEmpty ? 0.0 : avg(wins)
        let avgL = losses.isEmpty ? 0.0 : avg(losses)
        let sumW = wins.reduce(0.0, +)
        let sumL = abs(losses.reduce(0.0, +))
        let pf = sumL > 0 ? ((sumW / sumL * 100.0).rounded() / 100.0) : (sumW > 0 ? 99.0 : 0.0)

        var eq = 1.0
        var peak = 1.0
        var maxDD = 0.0
        var consec = 0
        var maxConsec = 0
        for r in net {
            eq *= (1.0 + r / 100.0)
            peak = max(peak, eq)
            let dd = peak > 0 ? (peak - eq) / peak * 100.0 : 0.0
            maxDD = max(maxDD, dd)
            if r <= 0 {
                consec += 1
                maxConsec = max(maxConsec, consec)
            } else {
                consec = 0
            }
        }

        let warn = values.count < 20 ? "样本不足(<20笔)，仅供参考" : "样本充足"
        return HorizonReturnStats(
            horizonLabel: label,
            sampleCount: values.count,
            winRatePct: winRate(net),
            avgGrossRetPct: avg(values),
            avgNetRetPct: avg(net),
            avgWinPct: avgW,
            avgLossPct: avgL,
            profitFactor: pf,
            maxDrawdownPct: (maxDD * 100.0).rounded() / 100.0,
            maxConsecLosses: maxConsec,
            sampleWarning: warn
        )
    }

    private static func winRate(_ arr: [Double]) -> Double {
        guard !arr.isEmpty else { return 0.0 }
        let w = arr.filter { $0 > 0 }.count
        return ((Double(w) / Double(arr.count) * 10000.0).rounded() / 100.0)
    }

    private static func avg(_ arr: [Double]) -> Double {
        guard !arr.isEmpty else { return 0.0 }
        return ((arr.reduce(0.0, +) / Double(arr.count) * 100.0).rounded() / 100.0)
    }
}
