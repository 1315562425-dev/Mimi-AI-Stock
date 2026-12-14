import Foundation

public struct RegimePerformanceBucket: Identifiable, Equatable {
    public var id: String { regime }
    public let regime: String
    public let signalCount: Int
    public let settledCount: Int
    public let avgRet3dPct: Double
    public let winRatePct: Double
}

public struct StrategyOptimizationProposal: Identifiable, Equatable {
    public var id: String { strategyName }
    public let strategyName: String
    public let isEffective: Bool
    public let overfitWarning: String
    public let suggestedAdjustment: String
    public let requiresManualApproval: Bool
}

/// 阶段五：六大策略多市场环境验证、样本外切分与 AI 辅助优化建议（绝不未经验证自动改写正式 80 分规则）
public enum Stage5BacktestValidationService {

    public static func evaluateByMarketRegime(db: MimiDatabase, strategyName: String) -> [RegimePerformanceBucket] {
        let rows = (try? db.query("SELECT * FROM strategy_signals WHERE strategy_name=? ORDER BY trade_date ASC", params: [.text(strategyName)])) ?? []
        var grouped: [String: [[String: Any]]] = [:]
        for r in rows {
            let reg = (r["market_regime"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "未知环境"
            grouped[reg, default: []].append(r)
        }
        return grouped.keys.sorted().map { reg in
            let list = grouped[reg] ?? []
            let settled = list.compactMap { $0["ret_3d"] as? Double }
            let wins = settled.filter { $0 > 0 }.count
            let avg3d = settled.isEmpty ? 0.0 : ((settled.reduce(0, +) / Double(settled.count) * 100.0).rounded() / 100.0)
            let wr = settled.isEmpty ? 0.0 : ((Double(wins) / Double(settled.count) * 10000.0).rounded() / 100.0)
            return RegimePerformanceBucket(
                regime: reg,
                signalCount: list.count,
                settledCount: settled.count,
                avgRet3dPct: avg3d,
                winRatePct: wr
            )
        }
    }

    /// 严格时间顺序样本外验证（前 70% 训练样本 vs 后 30% 样本外），防止过拟合与未来函数
    public static func outOfSampleSplitCheck(returnsChronological: [Double]) -> (inSampleAvg: Double, outSampleAvg: Double, overfitRisk: Bool) {
        guard returnsChronological.count >= 4 else {
            let avg = returnsChronological.isEmpty ? 0.0 : returnsChronological.reduce(0, +) / Double(returnsChronological.count)
            return (avg, avg, false)
        }
        let splitIdx = max(1, Int(Double(returnsChronological.count) * 0.7))
        let inS = Array(returnsChronological[..<splitIdx])
        let outS = Array(returnsChronological[splitIdx...])
        let inAvg = ((inS.reduce(0, +) / Double(inS.count)) * 100.0).rounded() / 100.0
        let outAvg = ((outS.reduce(0, +) / Double(outS.count)) * 100.0).rounded() / 100.0
        let overfit = inAvg > 1.0 && outAvg < 0.0
        return (inAvg, outAvg, overfit)
    }

    /// 根据真实回测统计生成优化建议（仅提议，requiresManualApproval 恒为 true）
    public static func generateOptimizationProposals(stats: [StrategyPerformanceStats]) -> [StrategyOptimizationProposal] {
        return stats.map { st in
            let effective = st.settled >= 5 && st.winRatePct >= 50.0 && st.profitFactor >= 1.2
            let overfit = st.settled < 5
                ? "已结算样本不足(\(st.settled)笔)，严禁据此调整正式参数"
                : (st.maxDrawdownPct > 15.0 ? "历史回撤偏大(\(st.maxDrawdownPct)%)，需检查弱势环境过滤条件" : "样本表现相对稳定")
            let advice = effective
                ? "保持当前触发条件，可继续在样本外跟踪验证"
                : "建议人工复核触发门槛与止损比例（不自动修改正式 80 分规则）"
            return StrategyOptimizationProposal(
                strategyName: st.strategy,
                isEffective: effective,
                overfitWarning: overfit,
                suggestedAdjustment: advice,
                requiresManualApproval: true
            )
        }
    }
}
