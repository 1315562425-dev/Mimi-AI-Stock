import Foundation

public struct PaperAccountSummary: Equatable {
    public let initialCapital: Double
    public let cash: Double
    public let frozen: Double
    public let marketValue: Double
    public let total: Double
    public let floatingPnl: Double
    public let realizedPnl: Double
    public let cumReturnPct: Double
    public let drawdownPct: Double
    public let maxDrawdownPct: Double
    public let positionCount: Int
    public let tradeCount: Int
    public let winRatePct: Double
    public let profitFactor: Double
}

public struct PaperPosition: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let tradeId: Int64
    public let qty: Int
    public let availQty: Int
    public let costPrice: Double
    public let buyPrice: Double
    public let buyDate: String
    public let stopLoss: Double
    public let takeProfit: Double
    public let lastPrice: Double
    public let holdDays: Int
}

public struct PaperTradeRecord: Identifiable, Equatable {
    public let id: Int64
    public let code: String
    public let name: String
    public let status: String
    public let buyDate: String
    public let buyPrice: Double
    public let qty: Int
    public let buyFee: Double
    public let sellDate: String
    public let sellPrice: Double?
    public let pnl: Double?
    public let pnlPct: Double?
    public let buyReason: String
    public let sellReason: String
}

public struct EquityPoint: Identifiable, Equatable {
    public var id: String { date }
    public let date: String
    public let total: Double
    public let cumReturn: Double
    public let drawdown: Double
}

/// 自动模拟交易引擎（10,000 元初始资金，2% 单笔风险，严格 T+1、涨跌停、100股整手，严禁真实券商下单）
public final class PaperTradingEngine {
    public let db: MimiDatabase
    public let accountConfig: AccountRiskConfig
    public let feeConfig: FeeConfig

    public init(db: MimiDatabase, accountConfig: AccountRiskConfig = AccountRiskConfig(), feeConfig: FeeConfig = FeeConfig()) {
        self.db = db
        self.accountConfig = accountConfig
        self.feeConfig = feeConfig
        try? ensureAccount()
    }

    public func ensureAccount() throws {
        let existing = try db.query("SELECT * FROM account WHERE id=1")
        if !existing.isEmpty { return }
        let cap = accountConfig.initialCapital
        let ts = MimiDatabase.nowString()
        try db.transaction { exec in
            try exec("INSERT INTO account(id,initial_capital,cash,frozen,created_at,updated_at) VALUES(1,?,?,?,?,?)",
                     [.double(cap), .double(cap), .double(0), .text(ts), .text(ts)])
            try exec("INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) VALUES(?,?,?,?,?,?,?,?)",
                     [.text(ts), .double(cap), .double(0), .double(cap), .double(0), .text("init"), .int(1), .text("初始化模拟账户")])
        }
    }

    public func resetAccount(initialCapital: Double? = nil) throws {
        _ = try? db.backup(tag: "before_reset")
        let cap = initialCapital ?? accountConfig.initialCapital
        let ts = MimiDatabase.nowString()
        try db.transaction { exec in
            try exec("DELETE FROM positions", [])
            try exec("DELETE FROM orders", [])
            try exec("DELETE FROM trades", [])
            try exec("DELETE FROM cash_ledger", [])
            try exec("DELETE FROM equity_curve", [])
            try exec("DELETE FROM account WHERE id=1", [])
            try exec("INSERT INTO account(id,initial_capital,cash,frozen,created_at,updated_at) VALUES(1,?,?,?,?,?)",
                     [.double(cap), .double(cap), .double(0), .text(ts), .text(ts)])
            try exec("INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) VALUES(?,?,?,?,?,?,?,?)",
                     [.text(ts), .double(cap), .double(0), .double(cap), .double(0), .text("init"), .int(1), .text("重置模拟账户")])
        }
    }

    public func summary() -> PaperAccountSummary {
        try? ensureAccount()
        let acc = (try? db.query("SELECT * FROM account WHERE id=1"))?.first ?? [:]
        let cash = (acc["cash"] as? Double) ?? accountConfig.initialCapital
        let frozen = (acc["frozen"] as? Double) ?? 0.0
        let initCap = (acc["initial_capital"] as? Double) ?? accountConfig.initialCapital

        let posList = listPositions()
        let mv = posList.reduce(0.0) { $0 + Double($1.qty) * $1.lastPrice }
        let costTot = posList.reduce(0.0) { $0 + Double($1.qty) * $1.costPrice }
        let floating = MarketRules.roundPrice(mv - costTot)

        let closedRows = (try? db.query("SELECT pnl FROM trades WHERE status='closed'")) ?? []
        let pnls = closedRows.compactMap { $0["pnl"] as? Double }
        let realized = MarketRules.roundPrice(pnls.reduce(0.0, +))
        let wins = pnls.filter { $0 > 0 }
        let losses = pnls.filter { $0 <= 0 }
        let winRate = pnls.isEmpty ? 0.0 : ((Double(wins.count) / Double(pnls.count) * 10000.0).rounded() / 100.0)
        let sumWin = wins.reduce(0.0, +)
        let sumLoss = abs(losses.reduce(0.0, +))
        let pf = sumLoss > 0 ? ((sumWin / sumLoss * 100.0).rounded() / 100.0) : (sumWin > 0 ? 99.0 : 0.0)

        let total = MarketRules.roundPrice(cash + frozen + mv)
        let cumRet = initCap > 0 ? (((total / initCap - 1.0) * 10000.0).rounded() / 100.0) : 0.0
        let peakRow = (try? db.query("SELECT COALESCE(MAX(total), ?) AS p FROM equity_curve", params: [.double(initCap)]))?.first
        let peak = max((peakRow?["p"] as? Double) ?? initCap, total)
        let curDd = peak > 0 ? (((peak - total) / peak * 10000.0).rounded() / 100.0) : 0.0
        let maxDdRow = (try? db.query("SELECT COALESCE(MAX(drawdown), 0) AS m FROM equity_curve"))?.first
        let maxDd = max((maxDdRow?["m"] as? Double) ?? 0.0, curDd)

        return PaperAccountSummary(
            initialCapital: initCap,
            cash: MarketRules.roundPrice(cash),
            frozen: MarketRules.roundPrice(frozen),
            marketValue: MarketRules.roundPrice(mv),
            total: total,
            floatingPnl: floating,
            realizedPnl: realized,
            cumReturnPct: cumRet,
            drawdownPct: curDd,
            maxDrawdownPct: maxDd,
            positionCount: posList.count,
            tradeCount: pnls.count,
            winRatePct: winRate,
            profitFactor: pf
        )
    }

    public func submitBuy(
        code rawCode: String,
        name: String,
        price: Double,
        prevClose: Double,
        volume: Double,
        stopLoss: Double,
        takeProfit: Double,
        reason: String = "模拟精选买入",
        tradeDate: String
    ) -> (ok: Bool, message: String) {
        let code = MarketRules.normalizeCode(rawCode)
        guard MarketRules.canBuy(price: price, prevClose: prevClose, volume: volume, code: code, name: name) else {
            return (false, "\(code) 涨停或停牌，禁止买入")
        }

        let currentPositions = listPositions()
        if currentPositions.contains(where: { $0.code == code }) {
            return (false, "已持有 \(code)，禁止重复买入")
        }
        if currentPositions.count >= accountConfig.maxPositions {
            return (false, "持仓已达上限 (\(accountConfig.maxPositions) 只)")
        }

        let sum = summary()
        let execPrice = MarketRules.roundPrice(price * (1.0 + feeConfig.slippage))
        let qty = TradePlanner.calcPositionSize(
            totalEquity: sum.total, availCash: sum.cash, buyPrice: execPrice, stopLoss: stopLoss,
            account: accountConfig, fees: feeConfig
        )
        guard qty >= 100 else {
            return (false, "按 2% 单笔风险与可用资金不足 100 股（1手）")
        }

        let amt = Double(qty) * execPrice
        let fee = TradePlanner.calcBuyFee(amount: amt, fees: feeConfig)
        let totalCost = amt + fee
        guard totalCost <= sum.cash else {
            return (false, "可用资金不足（含手续费需 \(String(format: "%.2f", totalCost)) 元）")
        }

        let newCash = MarketRules.roundPrice(sum.cash - totalCost)
        let costPerShare = ((totalCost / Double(qty)) * 10000.0).rounded() / 10000.0
        let ts = MimiDatabase.nowString()

        do {
            try db.transaction { exec in
                try exec("UPDATE account SET cash=?, updated_at=? WHERE id=1", [.double(newCash), .text(ts)])
                try exec(
                    "INSERT INTO trades(code,name,status,buy_time,buy_date,buy_price,qty,buy_fee,buy_slippage,stop_loss,take_profit,init_stop,buy_reason) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    [
                        .text(code), .text(name), .text("open"), .text(ts), .text(tradeDate),
                        .double(execPrice), .int(Int64(qty)), .double(fee), .double(feeConfig.slippage),
                        .double(stopLoss), .double(takeProfit), .double(stopLoss), .text(reason)
                    ]
                )
            }
            let tidRows = try db.query("SELECT MAX(id) AS tid FROM trades WHERE code=? AND status='open'", params: [.text(code)])
            let tid = (tidRows.first?["tid"] as? Int64) ?? 1

            try db.transaction { exec in
                try exec(
                    "INSERT INTO positions(code,name,trade_id,qty,avail_qty,cost_price,buy_price,buy_date,stop_loss,take_profit,max_hold_days,last_price,prev_close,last_update,hold_days) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    [
                        .text(code), .text(name), .int(tid), .int(Int64(qty)), .int(0), // T+1: 当日 avail_qty = 0
                        .double(costPerShare), .double(execPrice), .text(tradeDate),
                        .double(stopLoss), .double(takeProfit), .int(Int64(accountConfig.maxHoldDays)),
                        .double(price), .double(prevClose), .text(ts), .int(0)
                    ]
                )
                try exec(
                    "INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) VALUES(?,?,?,?,?,?,?,?)",
                    [.text(ts), .double(-totalCost), .double(0), .double(newCash), .double(sum.frozen), .text("buy"), .int(tid), .text("模拟买入 \(code) \(qty)股")]
                )
            }
            return (true, "模拟买入成功：\(code) \(qty)股 @ \(String(format: "%.2f", execPrice)) 元（T+1 当日不可卖）")
        } catch {
            return (false, "买入落库失败：\(error.localizedDescription)")
        }
    }

    public func submitSell(
        code rawCode: String,
        price: Double,
        prevClose: Double,
        volume: Double,
        reason: String = "模拟卖出",
        tradeDate: String
    ) -> (ok: Bool, message: String) {
        let code = MarketRules.normalizeCode(rawCode)
        guard let pos = listPositions().first(where: { $0.code == code }) else {
            return (false, "未持有 \(code)")
        }
        guard pos.availQty > 0 else {
            return (false, "\(code) 受 A 股 T+1 限制，当日买入不可卖出")
        }
        guard MarketRules.canSell(price: price, prevClose: prevClose, volume: volume, availQty: pos.availQty, code: code, name: pos.name) else {
            return (false, "\(code) 跌停或停牌，无法卖出")
        }

        let execPrice = MarketRules.roundPrice(price * (1.0 - feeConfig.slippage))
        let grossAmt = Double(pos.availQty) * execPrice
        let (sellFee, stampTax) = TradePlanner.calcSellCosts(amount: grossAmt, fees: feeConfig)
        let netProceeds = grossAmt - sellFee - stampTax
        let pnl = MarketRules.roundPrice(netProceeds - Double(pos.availQty) * pos.costPrice)
        let costBase = Double(pos.availQty) * pos.costPrice
        let pnlPct = costBase > 0 ? (((pnl / costBase) * 10000.0).rounded() / 100.0) : 0.0

        let sum = summary()
        let newCash = MarketRules.roundPrice(sum.cash + netProceeds)
        let ts = MimiDatabase.nowString()

        do {
            try db.transaction { exec in
                try exec("UPDATE account SET cash=?, updated_at=? WHERE id=1", [.double(newCash), .text(ts)])
                try exec(
                    "UPDATE trades SET status='closed', sell_time=?, sell_date=?, sell_price=?, sell_fee=?, sell_tax=?, sell_slippage=?, pnl=?, pnl_pct=?, sell_reason=? WHERE id=?",
                    [
                        .text(ts), .text(tradeDate), .double(execPrice), .double(sellFee), .double(stampTax),
                        .double(feeConfig.slippage), .double(pnl), .double(pnlPct), .text(reason), .int(pos.tradeId)
                    ]
                )
                try exec("DELETE FROM positions WHERE code=?", [.text(code)])
                try exec(
                    "INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) VALUES(?,?,?,?,?,?,?,?)",
                    [.text(ts), .double(netProceeds), .double(0), .double(newCash), .double(sum.frozen), .text("sell"), .int(pos.tradeId), .text("模拟卖出 \(code) \(pos.availQty)股")]
                )
            }
            return (true, "模拟卖出成功：\(code) 盈亏 \(String(format: "%+.2f", pnl)) 元 (\(String(format: "%+.2f%%", pnlPct)))")
        } catch {
            return (false, "卖出落库失败：\(error.localizedDescription)")
        }
    }

    public func rollTradingDay(currentDate: String) {
        let ts = MimiDatabase.nowString()
        try? db.execute(
            "UPDATE positions SET avail_qty=qty, hold_days=hold_days+1, last_update=? WHERE buy_date < ?",
            params: [.text(ts), .text(currentDate)]
        )
    }

    public func markToMarket(prices: [String: Double]) {
        let ts = MimiDatabase.nowString()
        try? db.transaction { exec in
            for (code, p) in prices where p > 0 {
                try exec("UPDATE positions SET last_price=?, last_update=? WHERE code=?", [.double(p), .text(ts), .text(code)])
            }
        }
    }

    @discardableResult
    public func recordEquitySnapshot(date: String) -> PaperAccountSummary {
        let sum = summary()
        let ts = MimiDatabase.nowString()
        try? db.execute(
            "INSERT OR REPLACE INTO equity_curve(date,cash,frozen,market_value,total,day_pnl,cum_return,drawdown,updated_at) VALUES(?,?,?,?,?,?,?,?,?)",
            params: [
                .text(date), .double(sum.cash), .double(sum.frozen), .double(sum.marketValue),
                .double(sum.total), .double(sum.floatingPnl), .double(sum.cumReturnPct), .double(sum.drawdownPct), .text(ts)
            ]
        )
        return sum
    }

    public func listPositions() -> [PaperPosition] {
        guard let rows = try? db.query("SELECT * FROM positions ORDER BY buy_date, code") else { return [] }
        return rows.compactMap { r in
            guard let code = r["code"] as? String else { return nil }
            let buyP = (r["buy_price"] as? Double) ?? 0.0
            return PaperPosition(
                code: code,
                name: (r["name"] as? String) ?? "",
                tradeId: (r["trade_id"] as? Int64) ?? 0,
                qty: Int((r["qty"] as? Int64) ?? 0),
                availQty: Int((r["avail_qty"] as? Int64) ?? 0),
                costPrice: (r["cost_price"] as? Double) ?? buyP,
                buyPrice: buyP,
                buyDate: (r["buy_date"] as? String) ?? "",
                stopLoss: (r["stop_loss"] as? Double) ?? 0.0,
                takeProfit: (r["take_profit"] as? Double) ?? 0.0,
                lastPrice: (r["last_price"] as? Double) ?? buyP,
                holdDays: Int((r["hold_days"] as? Int64) ?? 0)
            )
        }
    }

    public func listTrades() -> [PaperTradeRecord] {
        guard let rows = try? db.query("SELECT * FROM trades ORDER BY id DESC LIMIT 100") else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64, let code = r["code"] as? String else { return nil }
            return PaperTradeRecord(
                id: id, code: code,
                name: (r["name"] as? String) ?? "",
                status: (r["status"] as? String) ?? "open",
                buyDate: (r["buy_date"] as? String) ?? "",
                buyPrice: (r["buy_price"] as? Double) ?? 0.0,
                qty: Int((r["qty"] as? Int64) ?? 0),
                buyFee: (r["buy_fee"] as? Double) ?? 0.0,
                sellDate: (r["sell_date"] as? String) ?? "",
                sellPrice: r["sell_price"] as? Double,
                pnl: r["pnl"] as? Double,
                pnlPct: r["pnl_pct"] as? Double,
                buyReason: (r["buy_reason"] as? String) ?? "",
                sellReason: (r["sell_reason"] as? String) ?? ""
            )
        }
    }

    public func listEquityCurve() -> [EquityPoint] {
        guard let rows = try? db.query("SELECT * FROM equity_curve ORDER BY date ASC") else { return [] }
        return rows.compactMap { r in
            guard let date = r["date"] as? String, let total = r["total"] as? Double else { return nil }
            return EquityPoint(
                date: date,
                total: total,
                cumReturn: (r["cum_return"] as? Double) ?? 0.0,
                drawdown: (r["drawdown"] as? Double) ?? 0.0
            )
        }
    }
}
