import Foundation

public enum PreBuyStateCode: String, Codable, Equatable {
    case A, B, C, D, E, F, G

    public var label: String {
        switch self {
        case .A: return "等待买入"
        case .B: return "进入买入区间"
        case .C: return "买入条件确认"
        case .D: return "不追高"
        case .E: return "跌破买入区间"
        case .F: return "交易计划失效"
        case .G: return "重新评估"
        }
    }
}

public struct PreBuyEvaluation: Equatable {
    public let stateCode: PreBuyStateCode
    public let stateLabel: String
    public let conclusion: String
    public let opPrice: String
    public let reason: String
    public let triggerCond: String
    public let reverseCond: String
    public let riskHint: String
    public let nextStep: String
    public let entryZone: String
    public let breakoutPrice: Double
    public let pullbackPrice: Double
    public let stopLoss: Double
    public let takeProfit: Double
    public let qty: Int
    public let posPct: Double
    public let maxLoss: Double
    public let rewardRisk: Double
    public let noBuyReason: String
    public let invalidCond: String
}

public struct MarketRegimeAssessment: Equatable {
    public let marketOk: Bool
    public let advice: String       // 适合操作 / 谨慎操作 / 不适合操作
    public let riskLevel: String    // 低 / 中 / 高
    public let allowTrade: Bool
    public let reason: String
}

public struct WatchlistItem: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let score: Double
    public let price: Double
    public let evaluation: PreBuyEvaluation
    public let reasons: String
}

/// 自动驾驶引擎：市场环境分级、买入前状态机 (A~G) 与 3~5 只精选观察名单（对应 strategies/autopilot.py）
public enum AutopilotEngine {

    public static func evaluatePreBuyState(
        refClose: Double,
        currentPrice: Double,
        prevClose: Double,
        code: String,
        name: String,
        entryLow: Double,
        entryHigh: Double,
        stopLoss: Double,
        takeProfit: Double,
        ma20: Double? = nil,
        marketAllow: Bool = true,
        dataUsable: Bool = true,
        dataStatus: String = "延迟",
        totalEquity: Double = 10000.0,
        availCash: Double = 10000.0,
        reasons: String = ""
    ) -> PreBuyEvaluation {
        let qty = TradePlanner.calcPositionSize(totalEquity: totalEquity, availCash: availCash, buyPrice: entryHigh, stopLoss: stopLoss)
        let posPct = totalEquity > 0 ? ((Double(qty) * entryHigh / totalEquity * 1000.0).rounded() / 10.0) : 0.0
        let maxLoss = MarketRules.roundPrice(Double(qty) * max(0.01, entryHigh - stopLoss))
        let rr = ((takeProfit - refClose) / max(0.01, refClose - stopLoss) * 100.0).rounded() / 100.0
        let breakoutP = MarketRules.roundPrice(refClose * 1.015)
        let pullbackP = MarketRules.roundPrice(entryLow)
        let zoneStr = String(format: "%.2f ~ %.2f", entryLow, entryHigh)

        if !dataUsable || currentPrice <= 0 {
            return PreBuyEvaluation(
                stateCode: .G, stateLabel: PreBuyStateCode.G.label,
                conclusion: "数据异常或不足，暂停判断并等待重新评估",
                opPrice: "--",
                reason: "当前行情状态为【\(dataStatus)】，无法验证最新有效价格与成交条件。",
                triggerCond: "等待行情恢复正常且通过有效性校验",
                reverseCond: "行情恢复后重新计算区间与风控参数",
                riskHint: "行情异常期间强行下单极易发生滑点与错误成交。",
                nextStep: "保持观望，点击刷新行情或等待交易时段恢复。",
                entryZone: zoneStr, breakoutPrice: breakoutP, pullbackPrice: pullbackP,
                stopLoss: stopLoss, takeProfit: takeProfit,
                qty: 0, posPct: 0.0, maxLoss: 0.0, rewardRisk: rr,
                noBuyReason: "行情数据异常/缺失",
                invalidCond: String(format: "跌破 %.2f 元或大盘转弱", stopLoss)
            )
        }

        if !marketAllow || currentPrice <= stopLoss || (ma20 != nil && currentPrice < ma20! * 0.97) {
            let why = !marketAllow ? "大盘环境恶劣不适合开新仓" : String(format: "现价 %.2f 已跌破止损/关键支撑 %.2f", currentPrice, stopLoss)
            return PreBuyEvaluation(
                stateCode: .F, stateLabel: PreBuyStateCode.F.label,
                conclusion: "交易计划失效，放弃本次买入",
                opPrice: String(format: "止损失效线 %.2f", stopLoss),
                reason: why,
                triggerCond: "触发计划失效条件，立即停止执行原买入计划",
                reverseCond: "只有重新站上20日均线且大盘环境转强后才可重新评估",
                riskHint: "逆势或破位买入极易扩大亏损。",
                nextStep: "将该股移出今日买入队列，保持空仓等待。",
                entryZone: zoneStr, breakoutPrice: breakoutP, pullbackPrice: pullbackP,
                stopLoss: stopLoss, takeProfit: takeProfit,
                qty: 0, posPct: 0.0, maxLoss: 0.0, rewardRisk: rr,
                noBuyReason: why,
                invalidCond: String(format: "跌破 %.2f 元或大盘转弱", stopLoss)
            )
        }

        let isLU = MarketRules.isLimitUp(price: currentPrice, prevClose: prevClose, code: code, name: name)
        if isLU || currentPrice > entryHigh {
            let why = isLU ? String(format: "当前已涨停(%.2f)无法合理成交", currentPrice)
                           : String(format: "现价 %.2f 高于买入区间上沿 %.2f", currentPrice, entryHigh)
            return PreBuyEvaluation(
                stateCode: .D, stateLabel: PreBuyStateCode.D.label,
                conclusion: "不追高，放弃追买",
                opPrice: "仅限回落至 \(zoneStr) 区间",
                reason: "\(why)，追高会压缩盈亏比并放大回撤风险。",
                triggerCond: "价格回落至 \(zoneStr) 且缩量企稳",
                reverseCond: "若持续强势封板或脱离区间，则放弃本轮机会",
                riskHint: "高位追涨容易遭遇次日低开或冲高回落。",
                nextStep: "切勿追高下单，等待回踩确认或换其他观察标的。",
                entryZone: zoneStr, breakoutPrice: breakoutP, pullbackPrice: pullbackP,
                stopLoss: stopLoss, takeProfit: takeProfit,
                qty: qty, posPct: posPct, maxLoss: maxLoss, rewardRisk: rr,
                noBuyReason: why,
                invalidCond: String(format: "跌破 %.2f 元", stopLoss)
            )
        }

        if currentPrice < entryLow {
            return PreBuyEvaluation(
                stateCode: .E, stateLabel: PreBuyStateCode.E.label,
                conclusion: "跌破买入区间，暂不买入（禁止自动抄底）",
                opPrice: String(format: "观察支撑 %.2f ~ %.2f", stopLoss, entryLow),
                reason: String(format: "现价 %.2f 低于理想买入下沿 %.2f，需区分正常回踩还是趋势破坏。", currentPrice, entryLow),
                triggerCond: String(format: "企稳并重新站回 %.2f 上方且放量确认", entryLow),
                reverseCond: String(format: "若继续跌破止损线 %.2f，计划立即作废", stopLoss),
                riskHint: "下跌途中盲目抄底容易接飞刀；A股T+1当日买入无法止损。",
                nextStep: "严禁左侧抄底，耐心等待企稳信号或放弃该股。",
                entryZone: zoneStr, breakoutPrice: breakoutP, pullbackPrice: pullbackP,
                stopLoss: stopLoss, takeProfit: takeProfit,
                qty: 0, posPct: 0.0, maxLoss: 0.0, rewardRisk: rr,
                noBuyReason: "价格跌破买入区间，尚未企稳",
                invalidCond: String(format: "跌破 %.2f 元", stopLoss)
            )
        }

        if dataStatus == "实时" && currentPrice >= breakoutP && qty >= 100 {
            return PreBuyEvaluation(
                stateCode: .C, stateLabel: PreBuyStateCode.C.label,
                conclusion: "买入条件确认，可按计划模拟买入 \(qty) 股",
                opPrice: String(format: "%.2f（区间 %@）", currentPrice, zoneStr),
                reason: "满足放量突破/强支撑条件（\(String(reasons.prefix(60)))），且位于合理买入区间，盈亏比 \(rr):1。",
                triggerCond: String(format: "现价站稳 %.2f 且未涨停", breakoutP),
                reverseCond: String(format: "买入后若收盘跌破 %.2f，次日严格止损（T+1）", stopLoss),
                riskHint: String(format: "最大计划亏损约 %.2f 元（占账户约2%%），受T+1限制当日不可卖出。", maxLoss),
                nextStep: String(format: "按2%%风控买入 %d 股（占仓位 %.1f%%），同时挂好止损 %.2f 与止盈 %.2f。", qty, posPct, stopLoss, takeProfit),
                entryZone: zoneStr, breakoutPrice: breakoutP, pullbackPrice: pullbackP,
                stopLoss: stopLoss, takeProfit: takeProfit,
                qty: qty, posPct: posPct, maxLoss: maxLoss, rewardRisk: rr,
                noBuyReason: "若突发放量滞涨或大盘急跌则取消",
                invalidCond: String(format: "跌破 %.2f 元", stopLoss)
            )
        }

        let inZone = (currentPrice >= entryLow && currentPrice <= entryHigh)
        let stCode: PreBuyStateCode = inZone ? .B : .A
        return PreBuyEvaluation(
            stateCode: stCode, stateLabel: stCode.label,
            conclusion: "进入买入区间，等待走势确认（休市/延迟数据不触发即时买单）",
            opPrice: String(format: "买入区间 %@（突破参考 %.2f / 回踩参考 %.2f）", zoneStr, breakoutP, pullbackP),
            reason: "候选标的评分达标（\(String(reasons.prefix(60)))），当前为【\(dataStatus)】，需在真实交易时段确认承接后再介入。",
            triggerCond: String(format: "交易时段内放量站稳 %.2f 或缩量回踩 %.2f 不破", breakoutP, pullbackP),
            reverseCond: String(format: "高开超过 %.2f 放弃追高；跌破 %.2f 计划失效", entryHigh, stopLoss),
            riskHint: String(format: "若单笔按 %d 股计算，最大计划亏损约 %.2f 元。", qty, maxLoss),
            nextStep: "加入明日重点观察，等待开盘后按条件触发。",
            entryZone: zoneStr, breakoutPrice: breakoutP, pullbackPrice: pullbackP,
            stopLoss: stopLoss, takeProfit: takeProfit,
            qty: qty, posPct: posPct, maxLoss: maxLoss, rewardRisk: rr,
            noBuyReason: "非实时确认状态(\(dataStatus))或尚未确认承接",
            invalidCond: String(format: "跌破 %.2f 元", stopLoss)
        )
    }

    public static func assessMarket(indices: [IndexQuote], upCount: Double = 0, downCount: Double = 0, limitDownCount: Double = 0) -> MarketRegimeAssessment {
        guard !indices.isEmpty else {
            return MarketRegimeAssessment(marketOk: false, advice: "不适合操作", riskLevel: "高", allowTrade: false, reason: "行情接口异常，禁止交易")
        }
        let sh = indices.first { $0.code == "000001" } ?? indices[0]
        let shPct = sh.pctChg
        let tot = upCount + downCount
        if shPct <= -1.2 || limitDownCount >= 25 || (tot > 0 && upCount / tot < 0.28) {
            return MarketRegimeAssessment(
                marketOk: true, advice: "不适合操作", riskLevel: "高", allowTrade: false,
                reason: String(format: "上证 %+.2f%%，跌停 %d 家，赚钱效应恶劣，建议空仓防守", shPct, Int(limitDownCount))
            )
        }
        if shPct >= 0.3 && upCount > downCount && limitDownCount <= 10 {
            return MarketRegimeAssessment(
                marketOk: true, advice: "适合操作", riskLevel: "低", allowTrade: true,
                reason: String(format: "上证 %+.2f%%，涨 %d / 跌 %d，结构偏强可精选出击", shPct, Int(upCount), Int(downCount))
            )
        }
        return MarketRegimeAssessment(
            marketOk: true, advice: "谨慎操作", riskLevel: "中", allowTrade: true,
            reason: String(format: "上证 %+.2f%%，市场震荡分化，仅轻仓关注高分前排", shPct)
        )
    }

    public static func buildTomorrowWatchlist(
        candidates: [SelectedCandidate],
        regime: MarketRegimeAssessment,
        dataStatus: String = "延迟",
        totalEquity: Double = 10000.0,
        availCash: Double = 10000.0
    ) -> (items: [WatchlistItem], message: String) {
        guard regime.marketOk else {
            return ([], "行情异常，今日停止输出观察名单")
        }
        guard regime.allowTrade else {
            return ([], "今日空仓观察（大盘环境不适合操作，严格控制回撤）")
        }
        guard !candidates.isEmpty else {
            return ([], "今日空仓观察（暂无最新选股扫描结果）")
        }

        let minScore: Double = (regime.advice == "谨慎操作") ? 72.0 : StockScorer.defaultMinScore
        let pool = candidates.filter { $0.scoreDetail.hasSignal && $0.scoreDetail.score >= minScore }
            .sorted { $0.scoreDetail.score > $1.scoreDetail.score }
            .prefix(5)

        if pool.isEmpty {
            return ([], String(format: "今日空仓观察（无评分 ≥ %.0f 的高胜率达标股，不凑数）", minScore))
        }

        let items = pool.map { c -> WatchlistItem in
            let ev = evaluatePreBuyState(
                refClose: c.close, currentPrice: c.close, prevClose: c.close,
                code: c.code, name: c.name,
                entryLow: c.tradePlan.entryLow, entryHigh: c.tradePlan.entryHigh,
                stopLoss: c.tradePlan.stopLoss, takeProfit: c.tradePlan.takeProfit,
                marketAllow: regime.allowTrade, dataUsable: true, dataStatus: dataStatus,
                totalEquity: totalEquity, availCash: availCash,
                reasons: c.scoreDetail.reasons.joined(separator: "；")
            )
            return WatchlistItem(
                code: c.code, name: c.name, score: c.scoreDetail.score, price: c.close,
                evaluation: ev, reasons: c.scoreDetail.reasons.joined(separator: "；")
            )
        }
        return (items, String(format: "今日精选 %d 只（目标 3~5 只，门槛 ≥ %.0f 分）", items.count, minScore))
    }
}
