import Foundation

public struct BacktestTrade: Identifiable, Equatable {
    public let id: Int
    public let code: String
    public let name: String
    public let signalDate: String
    public let buyDate: String
    public let buyPrice: Double
    public let qty: Int
    public let stopLoss: Double
    public let takeProfit: Double
    public let sellDate: String
    public let sellPrice: Double
    public let fees: Double
    public let pnl: Double
    public let pnlPct: Double
    public let exitReason: String
}

public struct BacktestMetrics: Equatable {
    public let strategyKey: String
    public let totalReturnPct: Double
    public let maxDrawdownPct: Double
    public let winRatePct: Double
    public let profitFactor: Double
    public let tradeCount: Int
    public let finalEquity: Double
}

public struct BacktestOutcome: Equatable {
    public let metrics: BacktestMetrics
    public let equityCurve: [EquityPoint]
    public let trades: [BacktestTrade]
}

/// 无未来函数历史回测引擎（对应 backtest/engine.py：T日信号 -> T+1开盘买 -> T+2最早可卖，严格 T+1/涨跌停/停牌/税费滑点）
public enum BacktestEngine {

    public static func strategySignal(bar: IndicatorBar, strategyKey: String) -> (score: Double, hasSignal: Bool) {
        let detail = StockScorer.score(indicatorBar: bar)
        if strategyKey == "A" {
            return (detail.score, detail.hasSignal)
        }
        guard let ma5 = bar.ma5, let ma10 = bar.ma10, let ma20 = bar.ma20, bar.bar.close > 0 else {
            return (detail.score, false)
        }
        let close = bar.bar.close
        if strategyKey == "B" {
            let ok = detail.score >= 66.0
                && close > ma5 && ma5 > ma10 && ma10 > ma20
                && (bar.ma20Slope ?? -1) > 0
                && (bar.volRatio5.map { $0 >= 1.15 && $0 <= 3.5 } ?? false)
                && (bar.rsi14.map { $0 >= 50.0 && $0 <= 74.0 } ?? false)
                && (bar.ret5.map { $0 >= 0.0 && $0 <= 0.16 } ?? false)
            return (detail.score, ok)
        }
        if strategyKey == "C" {
            let nearMa = (close >= ma10 * 0.985) && (close <= ma5 * 1.02)
            let shrink = bar.volRatio5.map { $0 <= 1.25 } ?? true
            let ok = detail.score >= 58.0
                && (bar.ret20 ?? -1) >= 0.08
                && close > ma20
                && nearMa && shrink
            return (detail.score, ok)
        }
        return (detail.score, detail.hasSignal)
    }

    public static func run(
        universe: [StockInput],
        strategyKey: String = "A",
        account: AccountRiskConfig = AccountRiskConfig(),
        fees: FeeConfig = FeeConfig()
    ) -> BacktestOutcome {
        var indByCode: [String: (name: String, bars: [IndicatorBar], byDate: [String: Int])] = [:]
        var allDatesSet: Set<String> = []

        for s in universe {
            let inds = TechnicalIndicators.compute(bars: s.bars)
            guard inds.count >= 25 else { continue }
            var map: [String: Int] = [:]
            for (idx, b) in inds.enumerated() {
                map[b.bar.date] = idx
                allDatesSet.insert(b.bar.date)
            }
            indByCode[s.code] = (s.name, inds, map)
        }

        let dates = allDatesSet.sorted()
        guard !dates.isEmpty else {
            return BacktestOutcome(
                metrics: BacktestMetrics(strategyKey: strategyKey, totalReturnPct: 0, maxDrawdownPct: 0, winRatePct: 0, profitFactor: 0, tradeCount: 0, finalEquity: account.initialCapital),
                equityCurve: [], trades: []
            )
        }

        struct SimPos {
            let code: String
            let name: String
            let signalDate: String
            let buyDate: String
            let buyPrice: Double
            let qty: Int
            let buyFee: Double
            let stopLoss: Double
            let takeProfit: Double
            var holdDays: Int
        }

        var cash = account.initialCapital
        var positions: [String: SimPos] = [:]
        var pendingSignals: [(code: String, name: String, signalDate: String, score: Double, plan: TradePlan)] = []
        var trades: [BacktestTrade] = []
        var equityCurve: [EquityPoint] = []
        var peak = account.initialCapital

        for date in dates {
            // 1. 盘中/尾盘处理已有持仓退出（严格 T+1：buyDate < date 才可卖）
            var toClose: [(String, Double, String)] = []
            for (code, pos) in positions {
                guard let info = indByCode[code], let idx = info.byDate[date] else { continue }
                let bar = info.bars[idx].bar
                guard bar.volume > 0 else { continue } // 停牌不可卖
                guard pos.buyDate < date else { continue } // T+1 限制

                let prevC = idx > 0 ? info.bars[idx - 1].bar.close : bar.open
                if MarketRules.isLimitDown(price: bar.close, prevClose: prevC, code: code, name: pos.name) {
                    continue // 跌停不可卖
                }

                // 保守原则：同根 K 线先判止损，再判止盈
                if bar.open <= pos.stopLoss {
                    toClose.append((code, bar.open, "止损(开盘)"))
                } else if bar.low <= pos.stopLoss {
                    toClose.append((code, pos.stopLoss, "止损"))
                } else if bar.high >= pos.takeProfit {
                    toClose.append((code, pos.takeProfit, "止盈(2R)"))
                } else if pos.holdDays >= account.maxHoldDays {
                    toClose.append((code, bar.close, "到期平仓"))
                }
            }

            for (code, rawSellP, reason) in toClose {
                guard let pos = positions.removeValue(forKey: code) else { continue }
                let sellExec = MarketRules.roundPrice(rawSellP * (1.0 - fees.slippage))
                let gross = Double(pos.qty) * sellExec
                let (sFee, sTax) = TradePlanner.calcSellCosts(amount: gross, fees: fees)
                let net = gross - sFee - sTax
                cash += net
                let totalFees = MarketRules.roundPrice(pos.buyFee + sFee + sTax)
                let costTot = Double(pos.qty) * pos.buyPrice + pos.buyFee
                let pnl = MarketRules.roundPrice(net - costTot)
                let pnlPct = costTot > 0 ? (((pnl / costTot) * 10000.0).rounded() / 100.0) : 0.0
                trades.append(BacktestTrade(
                    id: trades.count + 1, code: code, name: pos.name,
                    signalDate: pos.signalDate, buyDate: pos.buyDate, buyPrice: pos.buyPrice, qty: pos.qty,
                    stopLoss: pos.stopLoss, takeProfit: pos.takeProfit,
                    sellDate: date, sellPrice: sellExec, fees: totalFees,
                    pnl: pnl, pnlPct: pnlPct, exitReason: reason
                ))
            }

            // 2. 执行昨日收盘产生的待买入信号（T+1 开盘买入）
            for sig in pendingSignals {
                guard positions.count < account.maxPositions else { break }
                guard positions[sig.code] == nil else { continue }
                guard let info = indByCode[sig.code], let idx = info.byDate[date] else { continue }
                let bar = info.bars[idx].bar
                guard bar.volume > 0, bar.open > 0 else { continue } // 停牌过滤
                let prevC = idx > 0 ? info.bars[idx - 1].bar.close : bar.open
                if MarketRules.isLimitUp(price: bar.open, prevClose: prevC, code: sig.code, name: sig.name) { continue }
                if bar.open > sig.plan.entryHigh { continue }

                let buyExec = MarketRules.roundPrice(bar.open * (1.0 + fees.slippage))
                guard buyExec > sig.plan.stopLoss else { continue }

                let equityNow = cash + positions.values.reduce(0.0) { $0 + Double($1.qty) * $1.buyPrice }
                let qty = TradePlanner.calcPositionSize(
                    totalEquity: equityNow, availCash: cash, buyPrice: buyExec, stopLoss: sig.plan.stopLoss,
                    account: account, fees: fees
                )
                guard qty >= 100 else { continue }
                let amt = Double(qty) * buyExec
                let bFee = TradePlanner.calcBuyFee(amount: amt, fees: fees)
                guard amt + bFee <= cash else { continue }

                cash -= (amt + bFee)
                positions[sig.code] = SimPos(
                    code: sig.code, name: sig.name, signalDate: sig.signalDate, buyDate: date,
                    buyPrice: buyExec, qty: qty, buyFee: bFee,
                    stopLoss: sig.plan.stopLoss, takeProfit: sig.plan.takeProfit, holdDays: 0
                )
            }
            pendingSignals.removeAll()

            // 3. 递增持仓天数 & 记录当日净值
            var mv = 0.0
            for key in Array(positions.keys) {
                positions[key]?.holdDays += 1
                if let info = indByCode[key], let idx = info.byDate[date] {
                    mv += Double(positions[key]!.qty) * info.bars[idx].bar.close
                } else {
                    mv += Double(positions[key]!.qty) * positions[key]!.buyPrice
                }
            }
            let totalEq = MarketRules.roundPrice(cash + mv)
            peak = max(peak, totalEq)
            let dd = peak > 0 ? (((peak - totalEq) / peak * 10000.0).rounded() / 100.0) : 0.0
            let cumRet = account.initialCapital > 0 ? (((totalEq / account.initialCapital - 1.0) * 10000.0).rounded() / 100.0) : 0.0
            equityCurve.append(EquityPoint(date: date, total: totalEq, cumReturn: cumRet, drawdown: dd))

            // 4. 收盘后扫描当日新信号（供次日 T+1 开盘买入）
            var newSigs: [(code: String, name: String, signalDate: String, score: Double, plan: TradePlan)] = []
            for (code, info) in indByCode {
                guard let idx = info.byDate[date] else { continue }
                let indBar = info.bars[idx]
                guard indBar.bar.volume > 0 else { continue }
                let (sc, ok) = strategySignal(bar: indBar, strategyKey: strategyKey)
                if ok {
                    let plan = TradePlanner.buildPlan(indicatorBar: indBar, account: account, fees: fees)
                    newSigs.append((code, info.name, date, sc, plan))
                }
            }
            pendingSignals = newSigs.sorted { $0.score > $1.score }.prefix(5).map { $0 }
        }

        let finalEq = equityCurve.last?.total ?? account.initialCapital
        let totalRet = account.initialCapital > 0 ? (((finalEq / account.initialCapital - 1.0) * 10000.0).rounded() / 100.0) : 0.0
        let maxDd = equityCurve.map { $0.drawdown }.max() ?? 0.0
        let wins = trades.filter { $0.pnl > 0 }
        let losses = trades.filter { $0.pnl <= 0 }
        let winRate = trades.isEmpty ? 0.0 : ((Double(wins.count) / Double(trades.count) * 10000.0).rounded() / 100.0)
        let sumWin = wins.reduce(0.0) { $0 + $1.pnl }
        let sumLoss = abs(losses.reduce(0.0) { $0 + $1.pnl })
        let pf = sumLoss > 0 ? ((sumWin / sumLoss * 100.0).rounded() / 100.0) : (sumWin > 0 ? 99.0 : 0.0)

        return BacktestOutcome(
            metrics: BacktestMetrics(
                strategyKey: strategyKey, totalReturnPct: totalRet, maxDrawdownPct: maxDd,
                winRatePct: winRate, profitFactor: pf, tradeCount: trades.count, finalEquity: finalEq
            ),
            equityCurve: equityCurve,
            trades: trades
        )
    }

    public static func compareABC(universe: [StockInput]) -> [BacktestOutcome] {
        ["A", "B", "C"].map { run(universe: universe, strategyKey: $0) }
    }
}
