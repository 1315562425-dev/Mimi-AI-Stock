import Foundation

public struct TheoreticalSignalStats: Equatable {
    public let total: Int
    public let tracked: Int
    public let upRatioPct: Double
    public let avgRetPct: Double
    public let maxGainPct: Double
    public let maxDdPct: Double
}

public struct PlannedSimStats: Equatable {
    public let eligible: Int
    public let winRatePct: Double
    public let avgNetRetPct: Double
}

public struct StrategyEvaluationReport: Equatable {
    public let theoretical: TheoreticalSignalStats
    public let plannedSim: PlannedSimStats
    public let actualPaper: PaperAccountSummary
}

/// 策略效果三轨分离评估器（对应 backtest/evaluator.py，绝不混用理论信号与模拟/实盘成交）
public enum StrategyEvaluator {

    public static func evaluate(signals: [SignalHistoryRecord], paperSummary: PaperAccountSummary) -> StrategyEvaluationReport {
        let total = signals.count
        let rets: [Double] = signals.compactMap { $0.ret5d ?? $0.ret3d ?? $0.ret1d }
        let tracked = rets.count
        let wins = rets.filter { $0 > 0 }
        let upRatio = tracked > 0 ? ((Double(wins.count) / Double(tracked) * 10000.0).rounded() / 100.0) : 0.0
        let avgRet = tracked > 0 ? ((rets.reduce(0.0, +) / Double(tracked) * 100.0).rounded() / 100.0) : 0.0
        let maxGain = signals.compactMap { $0.maxGain5d }.max() ?? 0.0
        let maxDd = signals.compactMap { $0.maxDd5d }.min() ?? 0.0

        let theo = TheoreticalSignalStats(
            total: total, tracked: tracked, upRatioPct: upRatio,
            avgRetPct: avgRet, maxGainPct: maxGain, maxDdPct: maxDd
        )

        // 计划模拟（仅统计 entryValid == 1 且有追踪结果）
        let validSigs = signals.filter { $0.entryValid == 1 && ($0.trackStatus == "completed" || $0.trackStatus == "partial") }
        var simRets: [Double] = []
        for s in validSigs where s.price > 0 {
            let gross: Double
            if s.hitSl == 1 && s.stopLoss > 0 {
                gross = (s.stopLoss / s.price - 1.0) * 100.0
            } else if s.hitTp == 1 && s.takeProfit > 0 {
                gross = (s.takeProfit / s.price - 1.0) * 100.0
            } else if let r = (s.ret5d ?? s.ret3d ?? s.ret1d) {
                gross = r
            } else {
                continue
            }
            simRets.append(gross - 0.25) // 约 0.25% 双边税费滑点
        }
        let simWins = simRets.filter { $0 > 0 }
        let simWinRate = simRets.isEmpty ? 0.0 : ((Double(simWins.count) / Double(simRets.count) * 10000.0).rounded() / 100.0)
        let simAvg = simRets.isEmpty ? 0.0 : ((simRets.reduce(0.0, +) / Double(simRets.count) * 100.0).rounded() / 100.0)

        let planned = PlannedSimStats(eligible: simRets.count, winRatePct: simWinRate, avgNetRetPct: simAvg)

        return StrategyEvaluationReport(theoretical: theo, plannedSim: planned, actualPaper: paperSummary)
    }
}
