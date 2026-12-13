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
    public let availQty: Int
    public let floatingPnl: Double
    public let floatingPnlPct: Double
    public let holdDays: Int
    public let estimatedRiskAmount: Double
    public let status: HoldingHealthStatus
    public let localDiagnosis: HoldingDiagnosis
    public let nextDayPlan: String
    public let dataStatus: String
}

public enum HoldingSmartManager {

    public static func evaluate(
        holding: UserHoldingRecord,
        currentPrice: Double,
        currentDate: String,
        isDataNormal: Bool = true,
        dataStatus: String = "实时"
    ) -> HoldingSmartReport {
        let price = currentPrice > 0 ? currentPrice : holding.costPrice
        let floating = MarketRules.roundPrice((price - holding.costPrice) * Double(holding.qty))
        let pct = holding.costPrice > 0 ? ((price - holding.costPrice) / holding.costPrice * 10000.0).rounded() / 100.0 : 0.0
        let days = max(0, daysBetween(from: holding.buyDate, to: currentDate))
        // T+1 规则：当日买入可卖为 0
        let availQty = (holding.buyDate == currentDate) ? 0 : holding.qty
        let estRisk = MarketRules.roundPrice(max(0.0, price - holding.stopLoss) * Double(holding.qty))

        let localDiag = PositionAdvisorService.diagnose(holding: holding, currentPrice: price, currentDate: currentDate)

        let status: HoldingHealthStatus
        let nextPlan: String
        if !isDataNormal || currentPrice <= 0 {
            status = .dataAbnormal
            nextPlan = "次日先核对最新有效行情，行情异常期间不盲目操作。"
        } else if price <= holding.stopLoss {
            status = .hitStopLoss
            nextPlan = availQty > 0
                ? String(format: "次日开盘/盘中严守纪律止损离场（止损价 %.2f），防止亏损扩大。", holding.stopLoss)
                : "受 T+1 限制今日不可卖，明日集合竞价及开盘重点观察是否反抽止损线。"
        } else if price <= holding.stopLoss * 1.02 {
            status = .nearStopLoss
            nextPlan = String(format: "距离止损线 %.2f 不足 2%%，次日若放量跌破立即执行止损。", holding.stopLoss)
        } else if price >= holding.takeProfit2 {
            status = .hitTP2
            nextPlan = String(format: "已达第二止盈 %.2f，次日冲高滞涨建议分批锁定全部或大部分利润。", holding.takeProfit2)
        } else if price >= holding.takeProfit1 {
            status = .hitTP1
            nextPlan = String(format: "已达第一止盈 %.2f，次日可减半兑现并把余仓止损上移至成本价 %.2f。", holding.takeProfit1, holding.costPrice)
        } else if price >= holding.takeProfit1 * 0.985 {
            status = .nearTakeProfit
            nextPlan = String(format: "接近第一止盈 %.2f，次日关注量能是否持续放大突破。", holding.takeProfit1)
        } else if days >= 5 && pct <= 0 {
            status = .logicInvalid
            nextPlan = "持仓已满 5 个交易日仍未走强，短线买入逻辑失效，次日择机换股或清仓。"
        } else {
            status = .normal
            nextPlan = String(format: "持仓结构正常，次日以 %.2f 为防守线、%.2f 为第一目标位按计划跟踪。", holding.stopLoss, holding.takeProfit1)
        }

        return HoldingSmartReport(
            holding: holding,
            currentPrice: price,
            availQty: availQty,
            floatingPnl: floating,
            floatingPnlPct: pct,
            holdDays: days,
            estimatedRiskAmount: estRisk,
            status: status,
            localDiagnosis: localDiag,
            nextDayPlan: nextPlan,
            dataStatus: dataStatus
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
