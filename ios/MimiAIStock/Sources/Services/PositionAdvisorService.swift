import Foundation

public struct UserHoldingRecord: Identifiable, Equatable {
    public let id: Int64
    public let code: String
    public let name: String
    public let buyPrice: Double
    public let qty: Int
    public let buyDate: String
    public let buyTime: String
    public let costPrice: Double
    public let fees: Double
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let status: String
    public let notes: String
    public let accountType: String
    public let deletedAt: String

    public init(
        id: Int64, code: String, name: String, buyPrice: Double, qty: Int,
        buyDate: String, buyTime: String = "09:30:00", costPrice: Double, fees: Double,
        stopLoss: Double, takeProfit1: Double, takeProfit2: Double,
        status: String, notes: String, accountType: String = "live", deletedAt: String = ""
    ) {
        self.id = id; self.code = code; self.name = name; self.buyPrice = buyPrice; self.qty = qty
        self.buyDate = buyDate; self.buyTime = buyTime; self.costPrice = costPrice; self.fees = fees
        self.stopLoss = stopLoss; self.takeProfit1 = takeProfit1; self.takeProfit2 = takeProfit2
        self.status = status; self.notes = notes; self.accountType = accountType; self.deletedAt = deletedAt
    }
}

public struct UserTradeActionRecord: Identifiable, Equatable {
    public let id: Int64
    public let holdingId: Int64
    public let tradeDate: String
    public let tradeTime: String
    public let code: String
    public let name: String
    public let actionType: String
    public let price: Double
    public let qty: Int
    public let fees: Double
    public let realizedPnl: Double?
    public let reason: String
    public let accountType: String

    public init(
        id: Int64, holdingId: Int64, tradeDate: String, tradeTime: String = "09:30:00",
        code: String, name: String, actionType: String, price: Double, qty: Int,
        fees: Double = 0.0, realizedPnl: Double?, reason: String, accountType: String = "live"
    ) {
        self.id = id; self.holdingId = holdingId; self.tradeDate = tradeDate; self.tradeTime = tradeTime
        self.code = code; self.name = name; self.actionType = actionType; self.price = price; self.qty = qty
        self.fees = fees; self.realizedPnl = realizedPnl; self.reason = reason; self.accountType = accountType
    }
}

public struct HoldingDiagnosis: Equatable {
    public let actionLabel: String
    public let conclusion: String
    public let triggerCond: String
    public let reverseCond: String
    public let riskHint: String
    public let nextStep: String
}

/// 个人持仓顾问（对应 strategies/position_advisor.py，存储于 user_holdings + user_trade_actions，与信号/模拟表严格隔离）
public final class PositionAdvisorService {
    private let db: MimiDatabase

    public init(db: MimiDatabase) {
        self.db = db
    }

    public func addHolding(
        code rawCode: String,
        name: String,
        buyPrice: Double,
        qty: Int,
        buyDate: String,
        buyTime: String = "09:30:00",
        fees: Double = 0.0,
        notes: String = ""
    ) -> (ok: Bool, message: String) {
        let code = MarketRules.normalizeCode(rawCode)
        guard code.count == 6, code.allSatisfy(\.isNumber) else {
            return (false, "股票代码必须为 6 位数字")
        }
        guard buyPrice > 0, qty > 0 else {
            return (false, "买入价格与数量必须大于 0")
        }
        let ts = MimiDatabase.nowString()

        // 若该实盘股票已存在未平仓记录，则按加权平均成本合并并记录分批买入流水
        if let existing = listHoldings(includeClosed: false).first(where: { $0.code == code }) {
            let totalCost = Double(existing.qty) * existing.costPrice + Double(qty) * buyPrice + fees
            let newQty = existing.qty + qty
            let newCost = ((totalCost / Double(newQty)) * 10000.0).rounded() / 10000.0
            let newFees = existing.fees + fees
            let sl = MarketRules.roundPrice(newCost * 0.95)
            let tp1 = MarketRules.roundPrice(newCost * 1.06)
            let tp2 = MarketRules.roundPrice(newCost * 1.12)
            do {
                try db.transaction { exec in
                    try exec(
                        "UPDATE user_holdings SET qty=?, cost_price=?, fees=?, stop_loss=?, take_profit1=?, take_profit2=?, notes=?, updated_at=? WHERE id=?",
                        [.int(Int64(newQty)), .double(newCost), .double(newFees), .double(sl), .double(tp1), .double(tp2),
                         .text(notes.isEmpty ? existing.notes : notes), .text(ts), .int(existing.id)]
                    )
                    try exec(
                        "INSERT INTO user_trade_actions(holding_id,ts,trade_date,trade_time,code,name,action_type,price,qty,fees,reason,account_type) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                        [.int(existing.id), .text(ts), .text(buyDate), .text(buyTime), .text(code), .text(existing.name),
                         .text("buy"), .double(buyPrice), .int(Int64(qty)), .double(fees),
                         .text(notes.isEmpty ? "分批买入加仓" : notes), .text("live")]
                    )
                }
                return (true, "已分批买入：\(code) \(existing.name) +\(qty)股，加权成本 \(String(format: "%.2f", newCost)) 元")
            } catch {
                return (false, "分批买入失败：\(error.localizedDescription)")
            }
        }

        let costPrice = (((buyPrice * Double(qty) + fees) / Double(qty)) * 10000.0).rounded() / 10000.0
        let sl = MarketRules.roundPrice(costPrice * 0.95)
        let tp1 = MarketRules.roundPrice(costPrice * 1.06)
        let tp2 = MarketRules.roundPrice(costPrice * 1.12)

        do {
            try db.transaction { exec in
                try exec(
                    "INSERT INTO user_holdings(code,name,buy_price,qty,buy_date,buy_time,cost_price,fees,strategy_name,stop_loss,take_profit1,take_profit2,trailing_stop,invalid_price,plan_days,status,notes,account_type,deleted_at,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    [
                        .text(code), .text(name.isEmpty ? code : name),
                        .double(buyPrice), .int(Int64(qty)), .text(buyDate), .text(buyTime), .double(costPrice), .double(fees),
                        .text("短线精选(1~5日)"), .double(sl), .double(tp1), .double(tp2), .double(sl), .double(sl),
                        .int(5), .text("open"), .text(notes), .text("live"), .text(""), .text(ts), .text(ts)
                    ]
                )
            }
            let hidRows = try db.query("SELECT MAX(id) AS hid FROM user_holdings WHERE code=?", params: [.text(code)])
            let hid = (hidRows.first?["hid"] as? Int64) ?? 1
            try db.execute(
                "INSERT INTO user_trade_actions(holding_id,ts,trade_date,trade_time,code,name,action_type,price,qty,fees,reason,account_type) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                params: [.int(hid), .text(ts), .text(buyDate), .text(buyTime), .text(code), .text(name.isEmpty ? code : name),
                         .text("buy"), .double(buyPrice), .int(Int64(qty)), .double(fees), .text(notes.isEmpty ? "用户手动录入建仓" : notes), .text("live")]
            )
            return (true, "已录入实盘持仓：\(code) \(name) \(qty)股 @ 成本 \(String(format: "%.2f", costPrice)) 元")
        } catch {
            return (false, "录入失败：\(error.localizedDescription)")
        }
    }

    public func updateHolding(
        id: Int64,
        name: String,
        buyPrice: Double,
        qty: Int,
        buyDate: String,
        buyTime: String,
        fees: Double,
        stopLoss: Double,
        takeProfit1: Double,
        takeProfit2: Double,
        notes: String
    ) -> (ok: Bool, message: String) {
        guard buyPrice > 0, qty > 0 else { return (false, "买入价与数量必须大于 0") }
        let costPrice = (((buyPrice * Double(qty) + fees) / Double(qty)) * 10000.0).rounded() / 10000.0
        let ts = MimiDatabase.nowString()
        do {
            try db.execute(
                "UPDATE user_holdings SET name=?, buy_price=?, qty=?, buy_date=?, buy_time=?, cost_price=?, fees=?, stop_loss=?, take_profit1=?, take_profit2=?, notes=?, updated_at=? WHERE id=?",
                params: [
                    .text(name), .double(buyPrice), .int(Int64(qty)), .text(buyDate), .text(buyTime),
                    .double(costPrice), .double(fees), .double(stopLoss), .double(takeProfit1), .double(takeProfit2),
                    .text(notes), .text(ts), .int(id)
                ]
            )
            return (true, "已更新持仓信息")
        } catch {
            return (false, "更新失败：\(error.localizedDescription)")
        }
    }

    /// 软删除实盘持仓（不生成虚假卖出记录，不删除真实成交历史）
    @discardableResult
    public func deleteHolding(id: Int64) -> (ok: Bool, message: String) {
        let ts = MimiDatabase.nowString()
        do {
            try db.execute("UPDATE user_holdings SET status='deleted', deleted_at=?, updated_at=? WHERE id=?", params: [.text(ts), .text(ts), .int(id)])
            return (true, "已删除持仓（历史成交已保留，可撤销恢复）")
        } catch {
            return (false, "删除失败：\(error.localizedDescription)")
        }
    }

    @discardableResult
    public func restoreHolding(id: Int64) -> (ok: Bool, message: String) {
        let ts = MimiDatabase.nowString()
        do {
            try db.execute("UPDATE user_holdings SET status=CASE WHEN qty>0 THEN 'open' ELSE 'closed' END, deleted_at='', updated_at=? WHERE id=?", params: [.text(ts), .int(id)])
            return (true, "已恢复持仓")
        } catch {
            return (false, "恢复失败：\(error.localizedDescription)")
        }
    }

    /// 按批次与 A 股 T+1 规则计算实盘持仓当前可卖数量（历史日期买入可卖，当日买入锁定）
    public func calcLiveSellableQty(holding: UserHoldingRecord, currentDate: String) -> Int {
        let actions = listActions(holdingId: holding.id).reversed() // 按时间正序
        var batches: [(date: String, remaining: Int)] = []
        for act in actions {
            if act.actionType == "buy" || act.actionType == "add" {
                batches.append((act.tradeDate, act.qty))
            } else {
                // FIFO 扣减已卖出数量
                var toSell = act.qty
                for i in 0..<batches.count where toSell > 0 {
                    let take = min(batches[i].remaining, toSell)
                    batches[i].remaining -= take
                    toSell -= take
                }
            }
        }
        if batches.isEmpty {
            return MarketRules.sellableQuantity(totalQty: holding.qty, buyDate: holding.buyDate, currentDate: currentDate)
        }
        let sellableFromBatches = batches.filter { $0.date < currentDate }.reduce(0) { $0 + max(0, $1.remaining) }
        return min(holding.qty, sellableFromBatches)
    }

    public func recordAction(holdingId: Int64, actionType: String, price: Double, qty: Int, tradeDate: String, tradeTime: String = "09:30:00", fees: Double = 0.0, reason: String = "") -> (ok: Bool, message: String) {
        guard let h = listHoldings(includeClosed: true).first(where: { $0.id == holdingId }) else {
            return (false, "未找到对应持仓记录")
        }
        guard price > 0, qty > 0 else {
            return (false, "价格与数量必须大于 0")
        }
        let ts = MimiDatabase.nowString()
        var newQty = h.qty
        var newCost = h.costPrice
        let newFees = h.fees + fees
        var newStatus = h.status
        var realizedPnl: Double? = nil

        if actionType == "add" || actionType == "buy" {
            let totalCost = Double(h.qty) * h.costPrice + Double(qty) * price + fees
            newQty = h.qty + qty
            newCost = ((totalCost / Double(newQty)) * 10000.0).rounded() / 10000.0
            newStatus = "open"
        } else {
            let sellable = calcLiveSellableQty(holding: h, currentDate: tradeDate)
            guard qty <= h.qty else { return (false, "卖出/减仓数量不能大于当前持仓 \(h.qty)") }
            guard qty <= sellable else { return (false, "当前可卖数量为 \(sellable) 股（当日买入受 A 股 T+1 限制）") }
            realizedPnl = MarketRules.roundPrice((price - h.costPrice) * Double(qty) - fees)
            newQty = h.qty - qty
            if newQty == 0 { newStatus = "closed" }
        }

        let normalizedAction = (actionType == "buy") ? "add" : actionType
        do {
            try db.transaction { exec in
                try exec("UPDATE user_holdings SET qty=?, cost_price=?, fees=?, status=?, updated_at=? WHERE id=?",
                         [.int(Int64(newQty)), .double(newCost), .double(newFees), .text(newStatus), .text(ts), .int(holdingId)])
                try exec(
                    "INSERT INTO user_trade_actions(holding_id,ts,trade_date,trade_time,code,name,action_type,price,qty,fees,realized_pnl,reason,account_type) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    [
                        .int(holdingId), .text(ts), .text(tradeDate), .text(tradeTime), .text(h.code), .text(h.name),
                        .text(normalizedAction), .double(price), .int(Int64(qty)), .double(fees),
                        realizedPnl.map { .double($0) } ?? .null,
                        .text(reason.isEmpty ? normalizedAction : reason),
                        .text("live")
                    ]
                )
            }
            return (true, "已记录实盘操作 \(normalizedAction == "add" ? "加仓" : "卖出")：\(h.code) \(qty)股")
        } catch {
            return (false, "操作失败：\(error.localizedDescription)")
        }
    }

    /// 离线文本/OCR 识别解析（提取 6 位股票代码、价格、数量）
    public static func parseHoldingText(_ text: String) -> (code: String?, price: Double?, qty: Int?) {
        let codeRegex = try? NSRegularExpression(pattern: #"\b(00\d{4}|30\d{4}|60\d{4}|68\d{4}|8\d{5}|4\d{5}|92\d{4})\b"#)
        let ns = text as NSString
        var code: String? = nil
        if let m = codeRegex?.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            code = ns.substring(with: m.range(at: 1))
        }

        let numRegex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)"#)
        let matches = numRegex?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? []
        var price: Double? = nil
        var qty: Int? = nil
        for m in matches {
            let s = ns.substring(with: m.range(at: 1))
            if s == code { continue }
            if let iv = Int(s), iv >= 100, iv % 100 == 0, qty == nil {
                qty = iv
            } else if let dv = Double(s), dv > 0.5, dv < 2000, price == nil {
                price = dv
            }
        }
        return (code, price, qty)
    }

    public static func diagnose(holding: UserHoldingRecord, currentPrice: Double, currentDate: String) -> HoldingDiagnosis {
        let sellable = MarketRules.sellableQuantity(totalQty: holding.qty, buyDate: holding.buyDate, currentDate: currentDate)
        let pnlPct = holding.costPrice > 0 ? ((currentPrice / holding.costPrice - 1.0) * 100.0) : 0.0

        if sellable == 0 {
            return HoldingDiagnosis(
                actionLabel: "T+1锁定",
                conclusion: String(format: "今日买入受 T+1 限制不可卖出（当前浮盈 %+.2f%%）", pnlPct),
                triggerCond: "次交易日开盘后解锁可卖",
                reverseCond: String(format: "若明日低开跌破止损线 %.2f，需果断止损", holding.stopLoss),
                riskHint: "T+1 锁定期内严禁补仓摊薄成本。",
                nextStep: "保持观察，等待明日开盘确认承接。"
            )
        }
        if currentPrice <= holding.stopLoss {
            return HoldingDiagnosis(
                actionLabel: "止损离场",
                conclusion: String(format: "现价 %.2f 已触及止损线 %.2f，建议执行止损", currentPrice, holding.stopLoss),
                triggerCond: String(format: "现价 ≤ %.2f", holding.stopLoss),
                reverseCond: "反抽不能站回成本线以上则坚决离场",
                riskHint: "拒绝扛单扩大亏损，单笔风控上限 2%。",
                nextStep: "卖出 \(sellable) 股并记录实际成交。"
            )
        }
        if currentPrice >= holding.takeProfit2 {
            return HoldingDiagnosis(
                actionLabel: "全部止盈",
                conclusion: String(format: "达到第二止盈目标 %.2f（浮盈 %+.2f%%），建议落袋为安", holding.takeProfit2, pnlPct),
                triggerCond: String(format: "现价 ≥ %.2f", holding.takeProfit2),
                reverseCond: "若冲高回落破 5 日线则立刻清仓",
                riskHint: "短线 1~5 日周期忌贪婪。",
                nextStep: "止盈卖出并记录操作。"
            )
        }
        if currentPrice >= holding.takeProfit1 {
            return HoldingDiagnosis(
                actionLabel: "分批止盈",
                conclusion: String(format: "到达第一止盈 %.2f（浮盈 %+.2f%%），可减仓一半并上移止损至成本 %.2f", holding.takeProfit1, pnlPct, holding.costPrice),
                triggerCond: String(format: "现价 ≥ %.2f", holding.takeProfit1),
                reverseCond: String(format: "回落跌破成本价 %.2f 清仓", holding.costPrice),
                riskHint: "锁定部分利润后剩余仓位零风险博弈。",
                nextStep: "减仓 50% 或上移止损保护。"
            )
        }
        return HoldingDiagnosis(
            actionLabel: "继续持有",
            conclusion: String(format: "运行在计划区间内（浮盈 %+.2f%%），持仓待涨", pnlPct),
            triggerCond: String(format: "放量突破 %.2f 看高一线", holding.takeProfit1),
            reverseCond: String(format: "跌破止损线 %.2f 离场", holding.stopLoss),
            riskHint: "严格遵守 1~5 日短线持有纪律。",
            nextStep: "继续持有观察。"
        )
    }

    public func listHoldings(includeClosed: Bool = false, includeDeleted: Bool = false) -> [UserHoldingRecord] {
        let sql: String
        if includeDeleted {
            sql = "SELECT * FROM user_holdings ORDER BY status DESC, id DESC"
        } else if includeClosed {
            sql = "SELECT * FROM user_holdings WHERE status != 'deleted' ORDER BY status DESC, id DESC"
        } else {
            sql = "SELECT * FROM user_holdings WHERE status='open' ORDER BY id DESC"
        }
        guard let rows = try? db.query(sql) else { return [] }
        return rows.compactMap(parseHoldingRow)
    }

    public func listDeletedHoldings(limit: Int = 20) -> [UserHoldingRecord] {
        guard let rows = try? db.query(
            "SELECT * FROM user_holdings WHERE status='deleted' ORDER BY deleted_at DESC, id DESC LIMIT ?",
            params: [.int(Int64(limit))]
        ) else { return [] }
        return rows.compactMap(parseHoldingRow)
    }

    private func parseHoldingRow(_ r: [String: Any]) -> UserHoldingRecord? {
        guard let id = r["id"] as? Int64, let code = r["code"] as? String else { return nil }
        return UserHoldingRecord(
            id: id, code: code,
            name: (r["name"] as? String) ?? code,
            buyPrice: (r["buy_price"] as? Double) ?? 0.0,
            qty: Int((r["qty"] as? Int64) ?? 0),
            buyDate: (r["buy_date"] as? String) ?? "",
            buyTime: (r["buy_time"] as? String) ?? "09:30:00",
            costPrice: (r["cost_price"] as? Double) ?? 0.0,
            fees: (r["fees"] as? Double) ?? 0.0,
            stopLoss: (r["stop_loss"] as? Double) ?? 0.0,
            takeProfit1: (r["take_profit1"] as? Double) ?? 0.0,
            takeProfit2: (r["take_profit2"] as? Double) ?? 0.0,
            status: (r["status"] as? String) ?? "open",
            notes: (r["notes"] as? String) ?? "",
            accountType: (r["account_type"] as? String) ?? "live",
            deletedAt: (r["deleted_at"] as? String) ?? ""
        )
    }

    public func listActions(holdingId: Int64? = nil, limit: Int = 50) -> [UserTradeActionRecord] {
        let rows: [[String: Any]]
        if let hid = holdingId {
            rows = (try? db.query(
                "SELECT * FROM user_trade_actions WHERE holding_id=? ORDER BY id DESC LIMIT ?",
                params: [.int(hid), .int(Int64(limit))]
            )) ?? []
        } else {
            rows = (try? db.query(
                "SELECT * FROM user_trade_actions ORDER BY id DESC LIMIT ?",
                params: [.int(Int64(limit))]
            )) ?? []
        }
        return rows.compactMap { (r: [String: Any]) -> UserTradeActionRecord? in
            guard let id = r["id"] as? Int64, let hid = r["holding_id"] as? Int64, let code = r["code"] as? String else { return nil }
            return UserTradeActionRecord(
                id: id, holdingId: hid,
                tradeDate: (r["trade_date"] as? String) ?? "",
                tradeTime: (r["trade_time"] as? String) ?? "09:30:00",
                code: code, name: (r["name"] as? String) ?? "",
                actionType: (r["action_type"] as? String) ?? "",
                price: (r["price"] as? Double) ?? 0.0,
                qty: Int((r["qty"] as? Int64) ?? 0),
                fees: (r["fees"] as? Double) ?? 0.0,
                realizedPnl: r["realized_pnl"] as? Double,
                reason: (r["reason"] as? String) ?? "",
                accountType: (r["account_type"] as? String) ?? "live"
            )
        }
    }

    public func getLiveCapitalConfig() -> (initialCapital: Double?, availableCash: Double?) {
        let initVal = (try? db.getKV("live_initial_capital"))?.flatMap(Double.init)
        let cashVal = (try? db.getKV("live_available_cash"))?.flatMap(Double.init)
        return (initVal, cashVal)
    }

    public func saveLiveCapitalConfig(initialCapital: Double?, availableCash: Double?) {
        if let v = initialCapital, v > 0 {
            try? db.setKV("live_initial_capital", value: String(format: "%.2f", v))
        } else {
            _ = try? db.execute("DELETE FROM kv WHERE key='live_initial_capital'")
        }
        if let c = availableCash, c >= 0 {
            try? db.setKV("live_available_cash", value: String(format: "%.2f", c))
        } else {
            _ = try? db.execute("DELETE FROM kv WHERE key='live_available_cash'")
        }
    }
}
