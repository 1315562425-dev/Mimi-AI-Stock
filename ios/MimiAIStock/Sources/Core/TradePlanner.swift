import Foundation

public struct AccountRiskConfig: Codable, Equatable {
    public let initialCapital: Double
    public let riskPerTrade: Double      // iOS 正式配置：0.02 (2%)
    public let maxPositions: Int
    public let maxPositionPct: Double
    public let maxHoldDays: Int

    public init(
        initialCapital: Double = 10000.0,
        riskPerTrade: Double = 0.02,
        maxPositions: Int = 3,
        maxPositionPct: Double = 0.45,
        maxHoldDays: Int = 5
    ) {
        self.initialCapital = initialCapital
        self.riskPerTrade = riskPerTrade
        self.maxPositions = maxPositions
        self.maxPositionPct = maxPositionPct
        self.maxHoldDays = maxHoldDays
    }
}

public struct FeeConfig: Codable, Equatable {
    public let commissionRate: Double
    public let commissionMin: Double
    public let stampTaxRate: Double
    public let transferFeeRate: Double
    public let slippage: Double

    public init(
        commissionRate: Double = 0.00025,
        commissionMin: Double = 5.0,
        stampTaxRate: Double = 0.0005,
        transferFeeRate: Double = 0.00001,
        slippage: Double = 0.001
    ) {
        self.commissionRate = commissionRate
        self.commissionMin = commissionMin
        self.stampTaxRate = stampTaxRate
        self.transferFeeRate = transferFeeRate
        self.slippage = slippage
    }
}

public struct StrategyPlanConfig: Codable, Equatable {
    public let atrStopMult: Double
    public let minStopPct: Double
    public let maxStopPct: Double
    public let rewardRisk: Double
    public let entryZonePct: Double
    public let minScore: Double

    public init(
        atrStopMult: Double = 1.5,
        minStopPct: Double = 0.03,
        maxStopPct: Double = 0.07,
        rewardRisk: Double = 2.0,
        entryZonePct: Double = 0.02,
        minScore: Double = 60.0
    ) {
        self.atrStopMult = atrStopMult
        self.minStopPct = minStopPct
        self.maxStopPct = maxStopPct
        self.rewardRisk = rewardRisk
        self.entryZonePct = entryZonePct
        self.minScore = minScore
    }
}

public struct TradePlan: Codable, Equatable {
    public let refClose: Double
    public let atr14: Double
    public let entryLow: Double
    public let entryHigh: Double
    public let breakoutPrice: Double
    public let pullbackPrice: Double
    public let stopLoss: Double
    public let takeProfit: Double
    public let stopPct: Double
    public let rewardRisk: Double
    public let invalidCondition: String
    public let suggestedQty: Int
    public let estimatedBuyFee: Double
    public let maxPlannedLoss: Double
}

/// 交易计划与 2% 单笔风控计算器（对应 screener.py::build_trade_plan + risk/manager.py）
public enum TradePlanner {

    public static func calcBuyFee(amount: Double, fees: FeeConfig = FeeConfig()) -> Double {
        guard amount > 0 else { return 0.0 }
        let comm = max(fees.commissionMin, amount * fees.commissionRate)
        let trans = amount * fees.transferFeeRate
        return MarketRules.roundPrice(comm + trans)
    }

    public static func calcSellCosts(amount: Double, fees: FeeConfig = FeeConfig()) -> (feeWithoutTax: Double, stampTax: Double) {
        guard amount > 0 else { return (0.0, 0.0) }
        let comm = max(fees.commissionMin, amount * fees.commissionRate)
        let trans = amount * fees.transferFeeRate
        let tax = amount * fees.stampTaxRate
        return (MarketRules.roundPrice(comm + trans), MarketRules.roundPrice(tax))
    }

    /// 计算买入股数（100 股整数倍，含手续费预留）
    public static func calcPositionSize(
        totalEquity: Double,
        availCash: Double,
        buyPrice: Double,
        stopLoss: Double,
        account: AccountRiskConfig = AccountRiskConfig(),
        fees: FeeConfig = FeeConfig()
    ) -> Int {
        guard totalEquity > 0, availCash > 0, buyPrice > 0 else { return 0 }
        let riskBudget = totalEquity * account.riskPerTrade
        let perShareRisk = max(buyPrice * 0.02, buyPrice - stopLoss)
        let byRisk = MarketRules.floorLot(riskBudget / perShareRisk)

        let maxPosAmt = totalEquity * account.maxPositionPct
        let maxCashAmt = min(availCash * 0.995, maxPosAmt)
        let byCash = MarketRules.floorLot(maxCashAmt / buyPrice)

        var qty = min(byRisk, byCash)
        if qty == 0 && byCash >= 100 {
            let oneLotRisk = 100.0 * perShareRisk
            if oneLotRisk <= riskBudget * 2.0 {
                qty = 100
            }
        }
        while qty >= 100 {
            let amt = Double(qty) * buyPrice
            if amt + calcBuyFee(amount: amt, fees: fees) <= availCash {
                return qty
            }
            qty -= 100
        }
        return 0
    }

    public static func buildPlan(
        indicatorBar row: IndicatorBar,
        totalEquity: Double = 10000.0,
        availCash: Double = 10000.0,
        strategy: StrategyPlanConfig = StrategyPlanConfig(),
        account: AccountRiskConfig = AccountRiskConfig(),
        fees: FeeConfig = FeeConfig()
    ) -> TradePlan {
        let close = row.bar.close
        let atr14 = (row.atr14 != nil && row.atr14!.isFinite) ? row.atr14! : close * 0.03

        let rawStopDist = strategy.atrStopMult * atr14
        let stopDist = max(close * strategy.minStopPct, min(close * strategy.maxStopPct, rawStopDist))

        let entryLow = MarketRules.roundPrice(close * 0.99)
        let entryHigh = MarketRules.roundPrice(close * (1.0 + strategy.entryZonePct))
        let breakoutPrice = MarketRules.roundPrice(close * 1.015)
        let pullbackPrice = entryLow
        let stopLoss = MarketRules.roundPrice(close - stopDist)
        let takeProfit = MarketRules.roundPrice(close + stopDist * strategy.rewardRisk)

        let qty = calcPositionSize(
            totalEquity: totalEquity,
            availCash: availCash,
            buyPrice: entryHigh,
            stopLoss: stopLoss,
            account: account,
            fees: fees
        )
        let estFee = calcBuyFee(amount: Double(qty) * entryHigh, fees: fees)
        let maxLoss = MarketRules.roundPrice(Double(qty) * max(0.01, entryHigh - stopLoss))

        return TradePlan(
            refClose: MarketRules.roundPrice(close),
            atr14: (atr14 * 1000.0).rounded() / 1000.0,
            entryLow: entryLow,
            entryHigh: entryHigh,
            breakoutPrice: breakoutPrice,
            pullbackPrice: pullbackPrice,
            stopLoss: stopLoss,
            takeProfit: takeProfit,
            stopPct: close > 0 ? MarketRules.roundPrice(stopDist / close * 100.0) : 0.0,
            rewardRisk: strategy.rewardRisk,
            invalidCondition: String(format: "跌破 %.2f 元或大盘转弱", stopLoss),
            suggestedQty: qty,
            estimatedBuyFee: estFee,
            maxPlannedLoss: maxLoss
        )
    }
}
