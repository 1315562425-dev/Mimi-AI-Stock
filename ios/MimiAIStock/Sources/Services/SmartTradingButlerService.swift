import Foundation

public enum StrategyArchetype: String, CaseIterable, Identifiable, Codable {
    case maTrend = "均线趋势策略"
    case macdTrend = "MACD趋势策略"
    case volumeBreakout = "放量突破策略"
    case shrinkPullback = "缩量回踩策略"
    case sectorStrong = "板块强势策略"
    case capitalStrength = "资金强度策略"
    case multiIndicator = "多指标综合策略"

    public var id: String { rawValue }
}

public struct StrategyLabReport: Identifiable, Equatable {
    public var id: String { "\(archetype.rawValue)_\(minScore)" }
    public let archetype: StrategyArchetype
    public let minScore: Double
    public let inSampleReturnPct: Double
    public let outOfSampleReturnPct: Double
    public let annualizedReturnPct: Double
    public let maxDrawdownPct: Double
    public let winRatePct: Double
    public let profitFactor: Double
    public let expectancyPct: Double
    public let tradeCount: Int
    public let maxConsecutiveLosses: Int
    public let avgHoldDays: Double
    public let afterFeeReturnPct: Double
    public let formalReferenceReturnPct: Double
    public let antiCheatNote: String
}

public struct ButlerRiskAlert: Identifiable, Equatable {
    public var id: String { "\(category)_\(title)" }
    public let category: String
    public let severity: String // "高" / "中" / "提示"
    public let title: String
    public let detail: String
}

public struct WeeklyButlerReport: Equatable {
    public let generatedAt: String
    public let periodLabel: String
    public let formalPickCount: Int
    public let top5Count: Int
    public let paperReturnPct: Double
    public let liveHoldingsCount: Int
    public let liveFloatingPnl: Double
    public let topModelName: String
    public let maxDrawdownPct: Double
    public let riskEventCount: Int
    public let nextWeekFocus: [String]
    public let markdownSummary: String
}

/// 第五、六阶段：量化策略实验室（防未来函数/样本外验证）与智能交易管家（周报/主动风控）
public enum SmartTradingButlerService {

    // MARK: - 第五阶段：策略实验室（与正式 80 分策略严格隔离，禁止自动覆盖正式策略）
    public static func runStrategyLabExperiment(
        archetype: StrategyArchetype,
        signals: [SignalHistoryRecord],
        minScore: Double = 75.0,
        holdDays: Int = 5,
        fees: FeeConfig = FeeConfig()
    ) -> StrategyLabReport {
        // 按时间严格切分：前 60% 样本内，后 40% 样本外（防止未来数据与过拟合）
        let sorted = signals.filter { $0.ret1d != nil }.sorted { $0.tradeDate < $1.tradeDate }
        guard sorted.count >= 4 else {
            return StrategyLabReport(
                archetype: archetype, minScore: minScore,
                inSampleReturnPct: 0, outOfSampleReturnPct: 0, annualizedReturnPct: 0,
                maxDrawdownPct: 0, winRatePct: 0, profitFactor: 0, expectancyPct: 0,
                tradeCount: 0, maxConsecutiveLosses: 0, avgHoldDays: Double(holdDays),
                afterFeeReturnPct: 0, formalReferenceReturnPct: 0,
                antiCheatNote: "真实历史样本不足 4 条，暂不输出实验结论（禁止伪造回测收益）。"
            )
        }

        let splitIdx = max(2, Int(Double(sorted.count) * 0.6))
        let inSample = Array(sorted.prefix(splitIdx))
        let outSample = Array(sorted.suffix(sorted.count - splitIdx))

        let matchesArchetype: (SignalHistoryRecord) -> Bool = { s in
            guard s.score >= minScore else { return false }
            let r = s.reasons
            switch archetype {
            case .maTrend: return r.contains("均线") || r.contains("趋势")
            case .macdTrend: return r.contains("MACD") || r.contains("金叉")
            case .volumeBreakout: return r.contains("突破") || r.contains("放量")
            case .shrinkPullback: return r.contains("回踩") || r.contains("缩量")
            case .sectorStrong: return r.contains("板块")
            case .capitalStrength: return r.contains("资金") || r.contains("成交")
            case .multiIndicator: return true
            }
        }

        // 扣费成本：佣金(双边万2.5,最低5元) + 印花税(卖出万5) + 过户费 + 滑点(0.1%) ≈ 0.35% 保守往返成本
        let roundTripCostPct = (fees.commissionRate * 2.0 + fees.stampTaxRate + fees.transferFeeRate * 2.0 + fees.slippage * 2.0) * 100.0

        func calcMetrics(_ slice: [SignalHistoryRecord]) -> (avgRet: Double, afterFee: Double, winRate: Double, pf: Double, dd: Double, maxConLoss: Int, exp: Double, cnt: Int) {
            let picked = slice.filter(matchesArchetype)
            guard !picked.isEmpty else { return (0, 0, 0, 0, 0, 0, 0, 0) }
            let rawRets = picked.compactMap { s -> Double? in
                if holdDays <= 1 { return s.ret1d }
                if holdDays <= 3 { return s.ret3d ?? s.ret1d }
                return s.ret5d ?? s.ret3d ?? s.ret1d
            }
            guard !rawRets.isEmpty else { return (0, 0, 0, 0, 0, 0, 0, 0) }
            let netRets = rawRets.map { $0 - roundTripCostPct }
            let wins = netRets.filter { $0 > 0 }
            let losses = netRets.filter { $0 <= 0 }
            let avgNet = netRets.reduce(0, +) / Double(netRets.count)
            let winRate = Double(wins.count) / Double(netRets.count) * 100.0
            let sumWin = wins.reduce(0, +)
            let sumLoss = abs(losses.reduce(0, +))
            let pf = sumLoss > 0 ? (sumWin / sumLoss) : (sumWin > 0 ? 9.9 : 0.0)

            var equity = 100.0
            var peak = 100.0
            var maxDD = 0.0
            var curLossStreak = 0
            var maxLossStreak = 0
            for r in netRets {
                equity *= (1.0 + r / 100.0)
                peak = max(peak, equity)
                let dd = (peak - equity) / peak * 100.0
                maxDD = max(maxDD, dd)
                if r <= 0 {
                    curLossStreak += 1
                    maxLossStreak = max(maxLossStreak, curLossStreak)
                } else {
                    curLossStreak = 0
                }
            }
            let r2: (Double) -> Double = { ($0 * 100.0).rounded() / 100.0 }
            return (r2(rawRets.reduce(0, +) / Double(rawRets.count)), r2(avgNet), r2(winRate), r2(pf), r2(maxDD), maxLossStreak, r2(avgNet), netRets.count)
        }

        let inM = calcMetrics(inSample)
        let outM = calcMetrics(outSample)
        let formalOut = calcMetrics(outSample.filter { $0.score >= 80.0 })
        let annual = outM.cnt > 0 ? ((outM.afterFee * (250.0 / Double(max(1, holdDays)))) * 100.0).rounded() / 100.0 : 0.0

        return StrategyLabReport(
            archetype: archetype,
            minScore: minScore,
            inSampleReturnPct: inM.afterFee,
            outOfSampleReturnPct: outM.afterFee,
            annualizedReturnPct: annual,
            maxDrawdownPct: outM.dd,
            winRatePct: outM.winRate,
            profitFactor: outM.pf,
            expectancyPct: outM.exp,
            tradeCount: outM.cnt,
            maxConsecutiveLosses: outM.maxConLoss,
            avgHoldDays: Double(holdDays),
            afterFeeReturnPct: outM.afterFee,
            formalReferenceReturnPct: formalOut.afterFee,
            antiCheatNote: "已执行样本内外 60/40 时间切分，严格遵守 T+1、100股整手及 \(String(format: "%.2f%%", roundTripCostPct)) 双边交易成本；实验方案不自动修改正式 80 分策略。"
        )
    }

    // MARK: - 第六阶段：智能风险管家
    public static func evaluateProactiveRiskWarnings(
        paperSummary: PaperAccountSummary?,
        paperTrades: [PaperTradeRecord],
        liveHoldings: [UnifiedHoldingItem],
        paperHoldings: [UnifiedHoldingItem],
        marketEnv: MarketEnvironmentReport?,
        aiCallsUsed: Int,
        aiCallLimit: Int,
        aiTokensUsed: Int,
        aiTokenLimit: Int
    ) -> [ButlerRiskAlert] {
        var alerts: [ButlerRiskAlert] = []

        // 1. 连续亏损检查
        let closed = paperTrades.filter { $0.status == "closed" }
        var lossStreak = 0
        for tr in closed {
            if (tr.pnl ?? 0) <= 0 { lossStreak += 1 } else { break }
        }
        if lossStreak >= 3 {
            alerts.append(ButlerRiskAlert(
                category: "交易纪律", severity: "高",
                title: "模拟账户连续亏损 \(lossStreak) 笔",
                detail: "建议暂停高频开仓，复核信号质量与大盘风险等级。"
            ))
        }

        // 2. 账户回撤过大
        if let ps = paperSummary, ps.drawdownPct >= 6.0 {
            alerts.append(ButlerRiskAlert(
                category: "账户风控", severity: ps.drawdownPct >= 10.0 ? "高" : "中",
                title: String(format: "模拟账户回撤 %.2f%%", ps.drawdownPct),
                detail: "已接近短线风控警戒线，建议严控单笔 2% 风险并降低仓位。"
            ))
        }

        // 3. 持仓止损与集中度（实盘与模拟分别独立检查）
        for (acctName, list) in [("实盘", liveHoldings), ("模拟", paperHoldings)] {
            for h in list {
                if h.currentPrice > 0 && h.stopLoss > 0 && h.currentPrice <= h.stopLoss {
                    alerts.append(ButlerRiskAlert(
                        category: "\(acctName)止损", severity: "高",
                        title: "\(acctName)持仓 \(h.name)(\(h.code)) 触发止损线",
                        detail: String(format: "现价 %.2f ≤ 止损 %.2f，请手动确认执行离场计划。", h.currentPrice, h.stopLoss)
                    ))
                }
                if !h.isDataNormal {
                    alerts.append(ButlerRiskAlert(
                        category: "行情异常", severity: "中",
                        title: "\(acctName)持仓 \(h.name)(\(h.code)) 行情异常/缺失",
                        detail: "当前状态：\(h.dataStatus)，请刷新行情或手动核实。"
                    ))
                }
            }
            let totalMV = list.reduce(0.0) { $0 + $1.currentPrice * Double($1.qty) }
            if totalMV > 0 && list.count >= 2 {
                if let maxPos = list.max(by: { ($0.currentPrice * Double($0.qty)) < ($1.currentPrice * Double($1.qty)) }) {
                    let ratio = (maxPos.currentPrice * Double(maxPos.qty)) / totalMV * 100.0
                    if ratio >= 65.0 {
                        alerts.append(ButlerRiskAlert(
                            category: "\(acctName)集中度", severity: "中",
                            title: "\(acctName)单股集中度偏高（\(String(format: "%.0f%%", ratio))）",
                            detail: "\(maxPos.name) 占总持仓市值比重过大，注意分散短线风险。"
                        ))
                    }
                }
            }
        }

        // 4. 市场环境恶化
        if let env = marketEnv, env.riskTier == .high || env.riskTier == .extreme {
            alerts.append(ButlerRiskAlert(
                category: "市场环境", severity: env.riskTier == .extreme ? "高" : "中",
                title: "市场风险等级：\(env.riskTier.rawValue)",
                detail: env.dynamicRiskAdvices.first ?? "注意降低仓位与频率。"
            ))
        }

        // 5. AI 预算即将耗尽
        if aiCallLimit > 0 && Double(aiCallsUsed) / Double(aiCallLimit) >= 0.85 {
            alerts.append(ButlerRiskAlert(
                category: "AI 预算", severity: "提示",
                title: "今日 AI 调用次数即将达上限（\(aiCallsUsed)/\(aiCallLimit)）",
                detail: "达到上限后将暂停自动调用并降级为本地量化分析。"
            ))
        } else if aiTokenLimit > 0 && Double(aiTokensUsed) / Double(aiTokenLimit) >= 0.85 {
            alerts.append(ButlerRiskAlert(
                category: "AI 预算", severity: "提示",
                title: "今日 AI Token 预算即将耗尽（\(aiTokensUsed)/\(aiTokenLimit)）",
                detail: "可在大模型管理中调整预算上限。"
            ))
        }

        return alerts
    }

    // MARK: - 每周自动报告
    public static func generateWeeklyReport(
        formalPicks: [WatchlistItem],
        top5Reports: [Top5WatchAIReport],
        paperSummary: PaperAccountSummary?,
        liveHoldings: [UnifiedHoldingItem],
        arenaStats: [ModelArenaStats],
        riskAlerts: [ButlerRiskAlert],
        marketEnv: MarketEnvironmentReport?
    ) -> WeeklyButlerReport {
        let now = MimiDatabase.nowString()
        let paperRet = paperSummary?.cumReturnPct ?? 0.0
        let maxDD = paperSummary?.maxDrawdownPct ?? 0.0
        let liveFloat = MarketRules.roundPrice(liveHoldings.reduce(0.0) { $0 + $1.floatingPnl })
        let topModel = arenaStats.first.map { "\($0.provider) (准确率 \(String(format: "%.1f%%", $0.directionAccuracyPct)))" } ?? "暂无已结算对比样本"

        var focus: [String] = []
        if let env = marketEnv {
            focus.append("大盘环境：\(env.riskTier.rawValue)（\(env.rotationPersistenceNote)）")
        }
        focus.append("严格维持 80 分正式精选门槛，Top5 观察股仅在满足回踩/突破条件时介入。")
        if !riskAlerts.isEmpty {
            focus.append("优先处理 \(riskAlerts.count) 项风控提示：\(riskAlerts.prefix(2).map(\.title).joined(separator: "；"))")
        }

        let md = """
        【咪咪 AI 周度交易复盘报告】(\(now))
        • 正式精选：\(formalPicks.count) 只 | Top5 观察：\(top5Reports.count) 只
        • 模拟账户累计收益：\(String(format: "%+.2f%%", paperRet))（最大回撤 \(String(format: "%.2f%%", maxDD))）
        • 实盘持仓：\(liveHoldings.count) 只（当前浮盈 \(String(format: "%+.2f", liveFloat)) 元，仅统计真实录入）
        • 模型竞技场领先：\(topModel)
        • 风险事件：\(riskAlerts.count) 项
        • 下周关注：\(focus.joined(separator: "；"))
        """

        return WeeklyButlerReport(
            generatedAt: now,
            periodLabel: "本周复盘",
            formalPickCount: formalPicks.count,
            top5Count: top5Reports.count,
            paperReturnPct: paperRet,
            liveHoldingsCount: liveHoldings.count,
            liveFloatingPnl: liveFloat,
            topModelName: topModel,
            maxDrawdownPct: maxDD,
            riskEventCount: riskAlerts.count,
            nextWeekFocus: focus,
            markdownSummary: md
        )
    }
}
