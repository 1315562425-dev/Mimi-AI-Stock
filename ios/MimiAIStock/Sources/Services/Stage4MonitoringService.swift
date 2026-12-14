import Foundation

public struct BuyConditionRecheckResult: Equatable {
    public let code: String
    public let name: String
    public let priceInZone: Bool
    public let marketOk: Bool
    public let sectorOk: Bool
    public let rewardRiskOk: Bool
    public let noMajorRisk: Bool
    public let shouldNotify: Bool
    public let summary: String
}

public struct AccountPositionAlert: Identifiable, Equatable {
    public var id: String { "\(accountType.rawValue)_\(code)_\(alertKind)" }
    public let accountType: TradeAccountType
    public let code: String
    public let name: String
    public let alertKind: String
    public let detail: String
    public let severity: String // "高" / "中" / "低"
    public let createdAt: String
}

public struct AIJudgmentChange: Equatable {
    public let code: String
    public let name: String
    public let oldVerdict: String
    public let newVerdict: String
    public let changed: Bool
    public let reason: String
    public let assessedAt: String
}

public struct AutoMarketDailyReport: Equatable {
    public let tradeDate: String
    public let marketSummary: String
    public let hotSectors: [String]
    public let weakSectors: [String]
    public let latentCount: Int
    public let formalPicksSummary: [String]
    public let top5Summary: [String]
    public let riskWarnings: [String]
    public let generatedAt: String
}

/// 阶段四：买入条件重检、双账户持仓监控提醒、AI判断变化对比与自动市场日报
public enum Stage4MonitoringService {

    /// 触发买入区间时，必须重新检查市场环境、板块、盈亏比与重大风险，满足条件才发出提醒
    public static func recheckBuyCondition(
        code: String,
        name: String,
        currentPrice: Double,
        entryLow: Double,
        entryHigh: Double,
        rewardRisk: Double,
        marketEnv: MarketEnvV2Result?,
        sectorRank: Int?,
        hasMajorRisk: Bool = false
    ) -> BuyConditionRecheckResult {
        let inZone = currentPrice >= entryLow * 0.995 && currentPrice <= entryHigh * 1.01
        let mOk = !(marketEnv?.allowEmptyPosition ?? false)
        let sOk = sectorRank.map { $0 <= 15 } ?? true
        let rrOk = rewardRisk >= 1.8
        let noRisk = !hasMajorRisk
        let notify = inZone && mOk && sOk && rrOk && noRisk

        var reasons: [String] = []
        if !inZone { reasons.append("未进入计划买入区间") }
        if !mOk { reasons.append("市场处于弱势/高风险环境") }
        if !sOk { reasons.append("所属板块强度转弱") }
        if !rrOk { reasons.append(String(format: "盈亏比 %.1f:1 低于 1.8", rewardRisk)) }
        if !noRisk { reasons.append("存在重大风险警示") }

        let summary = notify
            ? String(format: "%@(%@) 现价 %.2f 已进入买点区间且风控/环境/板块重检通过", name, code, currentPrice)
            : "暂不提醒买入：\(reasons.joined(separator: "；"))"

        return BuyConditionRecheckResult(
            code: code, name: name, priceInZone: inZone, marketOk: mOk,
            sectorOk: sOk, rewardRiskOk: rrOk, noMajorRisk: noRisk,
            shouldNotify: notify, summary: summary
        )
    }

    /// 实盘与模拟持仓分别监控，所有提醒必须明确标明账户类型
    public static func evaluatePositionAlerts(
        positions: [LedgerPosition],
        accountType: TradeAccountType
    ) -> [AccountPositionAlert] {
        let now = MimiDatabase.nowString()
        var alerts: [AccountPositionAlert] = []
        for p in positions {
            if p.stopLoss > 0 && p.lastPrice <= p.stopLoss * 1.01 {
                alerts.append(AccountPositionAlert(
                    accountType: accountType, code: p.code, name: p.name,
                    alertKind: "接近/触及止损",
                    detail: String(format: "[%@] %@(%@) 现价 %.2f 接近或跌破止损价 %.2f", accountType.displayName, p.name, p.code, p.lastPrice, p.stopLoss),
                    severity: "高", createdAt: now
                ))
            }
            if p.takeProfit > 0 && p.lastPrice >= p.takeProfit * 0.99 {
                alerts.append(AccountPositionAlert(
                    accountType: accountType, code: p.code, name: p.name,
                    alertKind: "接近止盈目标",
                    detail: String(format: "[%@] %@(%@) 现价 %.2f 接近止盈目标 %.2f", accountType.displayName, p.name, p.code, p.lastPrice, p.takeProfit),
                    severity: "中", createdAt: now
                ))
            }
        }
        return alerts
    }

    /// 保留旧报告并比较新旧 AI 判断变化
    public static func compareAIJudgment(old: JointResearchReport, new: JointResearchReport) -> AIJudgmentChange {
        let changed = old.finalVerdict != new.finalVerdict || old.item17WorthBuyingNow != new.item17WorthBuyingNow
        let reason = changed
            ? "裁决由「\(old.finalVerdict)」变为「\(new.finalVerdict)」，数据时间 \(new.dataTimestamp)"
            : "核心裁决保持一致（\(new.finalVerdict)）"
        return AIJudgmentChange(
            code: new.code, name: new.name,
            oldVerdict: old.finalVerdict, newVerdict: new.finalVerdict,
            changed: changed, reason: reason, assessedAt: MimiDatabase.nowString()
        )
    }

    /// 生成收盘后自动市场日报（基于真实扫描与板块数据，不编造）
    public static func generateDailyReport(
        tradeDate: String,
        marketEnv: MarketEnvV2Result?,
        hotSectors: [ScoredSector],
        potentialPool: [PotentialStockItem],
        formalPicks: [WatchlistItem],
        top5Reports: [JointResearchReport]
    ) -> AutoMarketDailyReport {
        let hot = hotSectors.prefix(5).map { String(format: "%@(%+.2f%%)", $0.name, $0.pctChg) }
        let weak = hotSectors.suffix(3).map { String(format: "%@(%+.2f%%)", $0.name, $0.pctChg) }
        let formal = formalPicks.map { String(format: "%@ %@ (%.1f分)", $0.code, $0.name, $0.score) }
        let top5 = top5Reports.map { "\($0.code) \($0.name): \($0.finalVerdict) [\($0.researchMode)]" }
        var risks: [String] = []
        if let env = marketEnv {
            risks.append(env.riskAdvice)
        }
        if formalPicks.isEmpty {
            risks.append("今日无标的达到 80 分正式精选门槛，按风控规则保持空仓或仅观察 Top5")
        }
        return AutoMarketDailyReport(
            tradeDate: tradeDate,
            marketSummary: marketEnv.map { "\($0.regimeLabel)（\($0.envScore)分）· \($0.indexSummary)" } ?? "暂无市场环境评估",
            hotSectors: hot,
            weakSectors: weak,
            latentCount: potentialPool.count,
            formalPicksSummary: formal,
            top5Summary: top5,
            riskWarnings: risks,
            generatedAt: MimiDatabase.nowString()
        )
    }
}
