import Foundation

public enum HoldingHealthStatus: String, Codable, Equatable {
    case normal = "正常持有"
    case nearStopLoss = "接近止损"
    case hitStopLoss = "触发止损"
    case nearTakeProfit = "接近止盈"
    case hitTP1 = "达到第一止盈"
    case hitTP2 = "达到第二止盈"
    case logicInvalid = "原始买入逻辑失效"
    case dataAbnormal = "行情异常，需要重新评估"
}

public struct HoldingSmartReport: Identifiable, Equatable {
    public var id: Int64 { holding.id }
    public let holding: UserHoldingRecord
    public let currentPrice: Double
    public let prevClose: Double
    public let availQty: Int
    public let floatingPnl: Double
    public let floatingPnlPct: Double
    public let todayPnl: Double
    public let todayPnlPct: Double
    public let stopLossDistPct: Double
    public let takeProfitDistPct: Double
    public let holdDays: Int
    public let estimatedRiskAmount: Double
    public let status: HoldingHealthStatus
    public let localDiagnosis: HoldingDiagnosis
    public let nextDayPlan: String
    public let dataSource: String
    public let updatedAt: String
    public let dataStatus: String
}

public enum HoldingSmartManager {

    /// 校验双源价格一致性（若差异 > 5% 标记异常）
    public static func validateCrossSourcePrice(primary: Double, secondary: Double?) -> Bool {
        guard primary > 0 else { return false }
        guard let sec = secondary, sec > 0 else { return true }
        return abs(primary - sec) / sec <= 0.05
    }

    public static func evaluate(
        holding: UserHoldingRecord,
        currentPrice: Double,
        currentDate: String,
        prevClose: Double? = nil,
        isDataNormal: Bool = true,
        isSuspended: Bool = false,
        dataSource: String = "本地成本",
        updatedAt: String = "--",
        dataStatus: String = "未刷新"
    ) -> HoldingSmartReport {
        let validPrice = isDataNormal && currentPrice > 0
        let price = validPrice ? currentPrice : holding.costPrice
        let pClose = (prevClose ?? 0) > 0 ? prevClose! : price

        // 浮动盈亏 = (现价 - 含费成本价) * 股数；今日盈亏 = (现价 - 昨收) * 股数
        let floating = validPrice ? MarketRules.roundPrice((price - holding.costPrice) * Double(holding.qty)) : 0.0
        let pct = (validPrice && holding.costPrice > 0) ? ((price - holding.costPrice) / holding.costPrice * 10000.0).rounded() / 100.0 : 0.0
        let tPnl = validPrice ? MarketRules.roundPrice((price - pClose) * Double(holding.qty)) : 0.0
        let tPct = (validPrice && pClose > 0) ? ((price - pClose) / pClose * 10000.0).rounded() / 100.0 : 0.0

        let slDist = (validPrice && price > 0) ? ((price - holding.stopLoss) / price * 10000.0).rounded() / 100.0 : 0.0
        let tpDist = (validPrice && price > 0) ? ((holding.takeProfit1 - price) / price * 10000.0).rounded() / 100.0 : 0.0

        let days = max(0, daysBetween(from: holding.buyDate, to: currentDate))
        let availQty = (holding.buyDate == currentDate) ? 0 : holding.qty
        let estRisk = MarketRules.roundPrice(max(0.0, price - holding.stopLoss) * Double(holding.qty))

        let localDiag = PositionAdvisorService.diagnose(holding: holding, currentPrice: price, currentDate: currentDate)

        let effectiveStatusLabel = isSuspended ? "停牌" : dataStatus
        let status: HoldingHealthStatus
        let nextPlan: String
        if !validPrice {
            status = .dataAbnormal
            nextPlan = "当前未获取到有效行情（\(effectiveStatusLabel)），请点击「刷新现价」后再做操作决策。"
        } else if isSuspended {
            status = .dataAbnormal
            nextPlan = "股票当前处于停牌状态，暂停买卖操作，等待复牌公告与首日集合竞价。"
        } else if price <= holding.stopLoss {
            status = .hitStopLoss
            nextPlan = availQty > 0
                ? String(format: "已跌破止损价 %.2f，严守纪律止损离场，防止亏损扩大。", holding.stopLoss)
                : "受 T+1 限制今日不可卖，明日集合竞价及开盘重点观察是否反抽止损线。"
        } else if price <= holding.stopLoss * 1.02 {
            status = .nearStopLoss
            nextPlan = String(format: "距离止损线 %.2f 不足 2%%，次日若放量跌破立即执行止损。", holding.stopLoss)
        } else if price >= holding.takeProfit2 {
            status = .hitTP2
            nextPlan = String(format: "已达第二止盈 %.2f，冲高滞涨建议分批锁定全部或大部分利润。", holding.takeProfit2)
        } else if price >= holding.takeProfit1 {
            status = .hitTP1
            nextPlan = String(format: "已达第一止盈 %.2f，可减半兑现并把余仓止损上移至成本价 %.2f。", holding.takeProfit1, holding.costPrice)
        } else if price >= holding.takeProfit1 * 0.985 {
            status = .nearTakeProfit
            nextPlan = String(format: "接近第一止盈 %.2f，关注量能是否持续放大突破。", holding.takeProfit1)
        } else if days >= 5 && pct <= 0 {
            status = .logicInvalid
            nextPlan = "持仓已满 5 个交易日仍未走强，短线买入逻辑失效，择机换股或清仓。"
        } else {
            status = .normal
            nextPlan = String(format: "持仓结构正常，以 %.2f 为防守线、%.2f 为第一目标位按计划跟踪。", holding.stopLoss, holding.takeProfit1)
        }

        return HoldingSmartReport(
            holding: holding,
            currentPrice: price,
            prevClose: pClose,
            availQty: availQty,
            floatingPnl: floating,
            floatingPnlPct: pct,
            todayPnl: tPnl,
            todayPnlPct: tPct,
            stopLossDistPct: slDist,
            takeProfitDistPct: tpDist,
            holdDays: days,
            estimatedRiskAmount: estRisk,
            status: status,
            localDiagnosis: localDiag,
            nextDayPlan: nextPlan,
            dataSource: dataSource,
            updatedAt: updatedAt,
            dataStatus: effectiveStatusLabel
        )
    }

    private static func daysBetween(from: String, to: String) -> Int {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let d1 = f.date(from: String(from.prefix(10))),
              let d2 = f.date(from: String(to.prefix(10))) else {
            return 1
        }
        return Calendar.current.dateComponents([.day], from: d1, to: d2).day ?? 1
    }
}
