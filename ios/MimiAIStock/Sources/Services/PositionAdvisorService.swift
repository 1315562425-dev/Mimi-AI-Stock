import Foundation

public struct UserHoldingRecord: Identifiable, Equatable {
    public let id: Int64
    public let code: String
    public let name: String
    public let buyPrice: Double
    public let qty: Int
    public let buyDate: String
    public let costPrice: Double
    public let fees: Double
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let status: String
    public let notes: String
}

public struct UserTradeActionRecord: Identifiable, Equatable {
    public let id: Int64
    public let holdingId: Int64
    public let tradeDate: String
    public let code: String
    public let name: String
    public let actionType: String
    public let price: Double
    public let qty: Int
    public let realizedPnl: Double?
    public let reason: String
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
        let costPrice = (((buyPrice * Double(qty) + fees) / Double(qty)) * 10000.0).rounded() / 10000.0
        let sl = MarketRules.roundPrice(costPrice * 0.95)
        let tp1 = MarketRules.roundPrice(costPrice * 1.06)
        let tp2 = MarketRules.roundPrice(costPrice * 1.12)
        let ts = MimiDatabase.nowString()

        do {
            try db.transaction { exec in
                try exec(
                    "INSERT INTO user_holdings(code,name,buy_price,qty,buy_date,cost_price,fees,strategy_name,stop_loss,take_profit1,take_profit2,trailing_stop,invalid_price,plan_days,status,notes,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    [
                        .text(code), .text(name.isEmpty ? code : name),
                        .double(buyPrice), .int(Int64(qty)), .text(buyDate), .double(costPrice), .double(fees),
                        .text("短线精选(1~5日)"), .double(sl), .double(tp1), .double(tp2), .double(sl), .double(sl),
                        .int(5), .text("open"), .text(notes), .text(ts), .text(ts)
                    ]
                )
            }
            let hidRows = try db.query("SELECT MAX(id) AS hid FROM user_holdings WHERE code=?", params: [.text(code)])
            let hid = (hidRows.first?["hid"] as? Int64) ?? 1
            try db.execute(
                "INSERT INTO user_trade_actions(holding_id,ts,trade_date,code,name,action_type,price,qty,fees,reason) VALUES(?,?,?,?,?,?,?,?,?,?)",
                params: [.int(hid), .text(ts), .text(buyDate), .text(code), .text(name.isEmpty ? code : name),
                         .text("buy"), .double(buyPrice), .int(Int64(qty)), .double(fees), .text(notes.isEmpty ? "用户手动录入建仓" : notes)]
            )
            return (true, "已录入持仓：\(code) \(name) \(qty)股 @ 成本 \(String(format: "%.2f", costPrice)) 元")
        } catch {
            return (false, "录入失败：\(error.localizedDescription)")
        }
    }

    public func recordAction(holdingId: Int64, actionType: String, price: Double, qty: Int, tradeDate: String, fees: Double = 0.0, reason: String = "") -> (ok: Bool, message: String) {
        guard let h = listHoldings(includeClosed: true).first(where: { $0.id == holdingId }) else {
            return (false, "未找到对应持仓记录")
        }
        guard price > 0, qty > 0 else {
            return (false, "价格与数量必须大于 0")
        }
        let ts = MimiDatabase.nowString()
        var newQty = h.qty
        var newCost = h.costPrice
        var newStatus = h.status
        var realizedPnl: Double? = nil

        if actionType == "add" {
            let totalCost = Double(h.qty) * h.costPrice + Double(qty) * price + fees
            newQty = h.qty + qty
            newCost = ((totalCost / Double(newQty)) * 10000.0).rounded() / 10000.0
        } else {
            guard qty <= h.qty else { return (false, "卖出/减仓数量不能大于当前持仓 \(h.qty)") }
            realizedPnl = MarketRules.roundPrice((price - h.costPrice) * Double(qty) - fees)
            newQty = h.qty - qty
            if newQty == 0 { newStatus = "closed" }
        }

        do {
            try db.transaction { exec in
                try exec("UPDATE user_holdings SET qty=?, cost_price=?, status=?, updated_at=? WHERE id=?",
                         [.int(Int64(newQty)), .double(newCost), .text(newStatus), .text(ts), .int(holdingId)])
                try exec(
                    "INSERT INTO user_trade_actions(holding_id,ts,trade_date,code,name,action_type,price,qty,fees,realized_pnl,reason) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                    [
                        .int(holdingId), .text(ts), .text(tradeDate), .text(h.code), .text(h.name),
                        .text(actionType), .double(price), .int(Int64(qty)), .double(fees),
                        realizedPnl.map { .double($0) } ?? .null,
                        .text(reason.isEmpty ? actionType : reason)
                    ]
                )
            }
            return (true, "已记录操作 \(actionType)：\(h.code) \(qty)股")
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

    public func listHoldings(includeClosed: Bool = false) -> [UserHoldingRecord] {
        let sql = includeClosed
            ? "SELECT * FROM user_holdings ORDER BY status DESC, id DESC"
            : "SELECT * FROM user_holdings WHERE status='open' ORDER BY id DESC"
        guard let rows = try? db.query(sql) else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64, let code = r["code"] as? String else { return nil }
            return UserHoldingRecord(
                id: id, code: code,
                name: (r["name"] as? String) ?? code,
                buyPrice: (r["buy_price"] as? Double) ?? 0.0,
                qty: Int((r["qty"] as? Int64) ?? 0),
                buyDate: (r["buy_date"] as? String) ?? "",
                costPrice: (r["cost_price"] as? Double) ?? 0.0,
                fees: (r["fees"] as? Double) ?? 0.0,
                stopLoss: (r["stop_loss"] as? Double) ?? 0.0,
                takeProfit1: (r["take_profit1"] as? Double) ?? 0.0,
                takeProfit2: (r["take_profit2"] as? Double) ?? 0.0,
                status: (r["status"] as? String) ?? "open",
                notes: (r["notes"] as? String) ?? ""
            )
        }
    }

    public func listActions(limit: Int = 50) -> [UserTradeActionRecord] {
        guard let rows = try? db.query("SELECT * FROM user_trade_actions ORDER BY id DESC LIMIT ?", params: [.int(Int64(limit))]) else { return [] }
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64, let hid = r["holding_id"] as? Int64, let code = r["code"] as? String else { return nil }
            return UserTradeActionRecord(
                id: id, holdingId: hid,
                tradeDate: (r["trade_date"] as? String) ?? "",
                code: code, name: (r["name"] as? String) ?? "",
                actionType: (r["action_type"] as? String) ?? "",
                price: (r["price"] as? Double) ?? 0.0,
                qty: Int((r["qty"] as? Int64) ?? 0),
                realizedPnl: r["realized_pnl"] as? Double,
                reason: (r["reason"] as? String) ?? ""
            )
        }
    }
}
