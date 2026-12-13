import Foundation

public struct SignalHistoryRecord: Identifiable, Equatable {
    public let id: Int64
    public let tradeDate: String
    public let code: String
    public let name: String
    public let sector: String
    public let rank: Int
    public let score: Double
    public let price: Double
    public let entryLow: Double
    public let entryHigh: Double
    public let stopLoss: Double
    public let takeProfit: Double
    public let reason: String
    public let ret1d: Double?
    public let ret3d: Double?
    public let ret5d: Double?
    public let maxGain5d: Double?
    public let maxDd5d: Double?
    public let hitTp: Int
    public let hitSl: Int
    public let entryValid: Int?
    public let trackStatus: String
}

/// 历史信号追踪引擎（对应 strategies/signal_tracker.py，与实际交易/模拟交易严格分离）
public final class SignalTrackerService {
    private let repo: MarketRepository
    private let db: MimiDatabase

    public init(repo: MarketRepository, db: MimiDatabase) {
        self.repo = repo
        self.db = db
    }

    @discardableResult
    public func saveDailySignals(candidates: [SelectedCandidate], dataSource: String, dataTime: String, topN: Int = 20) -> Int {
        guard !candidates.isEmpty else { return 0 }
        let nowStr = MimiDatabase.nowString()
        var saved = 0

        try? db.transaction { exec in
            for c in candidates.prefix(topN) {
                let existing = try? db.query("SELECT 1 FROM signal_history WHERE trade_date=? AND code=?",
                                             params: [.text(c.tradeDate), .text(c.code)])
                if let existing, !existing.isEmpty { continue }

                let subObj: [String: Double] = [
                    "trend": c.scoreDetail.subScores.trend,
                    "vol_amt": c.scoreDetail.subScores.volAmt,
                    "sector": c.scoreDetail.subScores.sector,
                    "fund_flow": c.scoreDetail.subScores.fundFlow,
                    "pattern": c.scoreDetail.subScores.pattern,
                    "risk_deduct": c.scoreDetail.subScores.riskDeduct
                ]
                let subJSON = (try? JSONSerialization.data(withJSONObject: subObj)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"

                try exec(
                    "INSERT INTO signal_history(trade_date,code,name,sector,rank,score,sub_scores,price,amount,pct_chg,entry_low,entry_high,stop_loss,take_profit,hold_days,reason,risk_hint,no_buy_reason,strategy_ver,data_source,data_time,created_at,track_status) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    [
                        .text(c.tradeDate), .text(c.code), .text(c.name), .text(c.sector),
                        .int(Int64(c.rank)), .double(c.scoreDetail.score), .text(subJSON),
                        .double(c.close), .double(c.amount), .double(c.pctChg),
                        .double(c.tradePlan.entryLow), .double(c.tradePlan.entryHigh),
                        .double(c.tradePlan.stopLoss), .double(c.tradePlan.takeProfit),
                        .int(5),
                        .text(c.scoreDetail.reasons.joined(separator: "；")),
                        .text(c.scoreDetail.riskHints.joined(separator: "；")),
                        .text(c.scoreDetail.noBuyReason),
                        .text("v2.0"), .text(dataSource), .text(dataTime), .text(nowStr), .text("pending")
                    ]
                )
                saved += 1
            }
        }
        return saved
    }

    public func trackPendingSignals(limit: Int = 100) async -> (updated: Int, missing: Int) {
        guard let rows = try? db.query(
            "SELECT * FROM signal_history WHERE track_status IN ('pending', 'partial') ORDER BY trade_date DESC LIMIT ?",
            params: [.int(Int64(limit))]
        ) else { return (0, 0) }

        let latestTD = repo.lastCompletedTradingDay()
        var updated = 0
        var missing = 0

        for sig in rows {
            guard let id = sig["id"] as? Int64,
                  let td = sig["trade_date"] as? String,
                  let code = sig["code"] as? String else { continue }
            if td >= latestTD { continue }

            let (hist, _, _) = await repo.getHist(code: code, days: 60)
            let after = hist.filter { $0.date > td }.sorted { $0.date < $1.date }
            if after.isEmpty {
                try? db.execute("UPDATE signal_history SET track_status='missing', tracked_at=? WHERE id=?",
                                params: [.text(MimiDatabase.nowString()), .int(id)])
                missing += 1
                continue
            }

            let basePrice = (sig["price"] as? Double) ?? 0.0
            guard basePrice > 0 else { continue }
            let tp = (sig["take_profit"] as? Double) ?? 0.0
            let sl = (sig["stop_loss"] as? Double) ?? 0.0
            let entryHigh = (sig["entry_high"] as? Double) ?? 0.0
            let name = (sig["name"] as? String) ?? ""

            let d1 = after[0]
            let r1 = ((d1.close / basePrice - 1.0) * 10000.0).rounded() / 100.0
            let r3: Double? = after.count >= 3 ? (((after[2].close / basePrice - 1.0) * 10000.0).rounded() / 100.0) : nil
            let r5: Double? = after.count >= 5 ? (((after[4].close / basePrice - 1.0) * 10000.0).rounded() / 100.0) : nil

            let win5 = Array(after.prefix(5))
            let maxHigh = win5.map { $0.high }.max() ?? basePrice
            let minLow = win5.map { $0.low }.min() ?? basePrice
            let maxGain = ((maxHigh / basePrice - 1.0) * 10000.0).rounded() / 100.0
            let maxDd = ((minLow / basePrice - 1.0) * 10000.0).rounded() / 100.0

            let hitTp = (tp > 0 && maxHigh >= tp) ? 1 : 0
            let hitSl = (sl > 0 && minLow <= sl) ? 1 : 0
            let suspDays = win5.filter { $0.volume <= 0 }.count
            let entryValid = (entryHigh > 0 && d1.open <= entryHigh && !MarketRules.isLimitUp(price: d1.open, prevClose: basePrice, code: code, name: name) && d1.volume > 0) ? 1 : 0
            let status = win5.count >= 5 ? "completed" : "partial"

            try? db.execute(
                "UPDATE signal_history SET ret_1d=?,ret_3d=?,ret_5d=?,max_gain_5d=?,max_dd_5d=?,hit_tp=?,hit_sl=?,suspended_days=?,entry_valid=?,track_status=?,tracked_at=? WHERE id=?",
                params: [
                    .double(r1),
                    r3.map { .double($0) } ?? .null,
                    r5.map { .double($0) } ?? .null,
                    .double(maxGain), .double(maxDd),
                    .int(Int64(hitTp)), .int(Int64(hitSl)), .int(Int64(suspDays)),
                    .int(Int64(entryValid)), .text(status), .text(MimiDatabase.nowString()), .int(id)
                ]
            )
            updated += 1
        }
        return (updated, missing)
    }

    public func queryHistory(limit: Int = 100) -> [SignalHistoryRecord] {
        guard let rows = try? db.query("SELECT * FROM signal_history ORDER BY trade_date DESC, rank ASC LIMIT ?", params: [.int(Int64(limit))]) else {
            return []
        }
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64,
                  let td = r["trade_date"] as? String,
                  let code = r["code"] as? String else { return nil }
            return SignalHistoryRecord(
                id: id, tradeDate: td, code: code,
                name: (r["name"] as? String) ?? "",
                sector: (r["sector"] as? String) ?? "",
                rank: Int((r["rank"] as? Int64) ?? 0),
                score: (r["score"] as? Double) ?? 0.0,
                price: (r["price"] as? Double) ?? 0.0,
                entryLow: (r["entry_low"] as? Double) ?? 0.0,
                entryHigh: (r["entry_high"] as? Double) ?? 0.0,
                stopLoss: (r["stop_loss"] as? Double) ?? 0.0,
                takeProfit: (r["take_profit"] as? Double) ?? 0.0,
                reason: (r["reason"] as? String) ?? "",
                ret1d: r["ret_1d"] as? Double,
                ret3d: r["ret_3d"] as? Double,
                ret5d: r["ret_5d"] as? Double,
                maxGain5d: r["max_gain_5d"] as? Double,
                maxDd5d: r["max_dd_5d"] as? Double,
                hitTp: Int((r["hit_tp"] as? Int64) ?? 0),
                hitSl: Int((r["hit_sl"] as? Int64) ?? 0),
                entryValid: (r["entry_valid"] as? Int64).map { Int($0) },
                trackStatus: (r["track_status"] as? String) ?? "pending"
            )
        }
    }
}
