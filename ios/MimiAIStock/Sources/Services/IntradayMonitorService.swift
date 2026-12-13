import Foundation

public struct IntradayAlertItem: Identifiable, Equatable {
    public let id: Int64
    public let tradeDate: String
    public let ts: String
    public let phase: String
    public let code: String
    public let name: String
    public let price: Double
    public let pctChg: Double
    public let alertType: String
    public let score: Double
    public let reason: String
    public let source: String
    public let dataStatus: String
}

/// 盘中实时监控引擎（对应 strategies/intraday_monitor.py）
public final class IntradayMonitorService {
    private let repo: MarketRepository
    private let db: MimiDatabase

    public init(repo: MarketRepository, db: MimiDatabase) {
        self.repo = repo
        self.db = db
    }

    public func scan(simTest: Bool = false, now: Date = Date()) async -> (ok: Bool, blocked: Bool, alerts: [IntradayAlertItem], message: String) {
        let isTD = repo.isTradingDay(now)
        let st = MarketRules.marketStatus(date: now, isTradingDay: isTD)
        if !st.canMonitorLive && !simTest {
            return (false, true, [], "当前为【\(st.label)】，禁止触发真实盘中异动信号（如需演练请开启模拟演练模式）")
        }

        let spotRes = await repo.provider.spotPage(page: 1, pageSize: 100, isTradingDay: isTD)
        guard spotRes.ok && !spotRes.items.isEmpty else {
            return (false, false, [], "行情异常/缺失：\(spotRes.error)")
        }

        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let td = f.string(from: now)
        let ts = MimiDatabase.nowString()
        let statusLabel = simTest ? "模拟演练(不入库)" : spotRes.statusLabel

        var out: [IntradayAlertItem] = []
        for q in spotRes.items {
            if MarketRules.isST(name: q.name) || MarketRules.boardOf(code: q.code) == .bj { continue }
            guard q.price > 2.0, q.amount >= 5e7, q.volume > 0 else { continue }

            var alertType = ""
            var reason = ""
            var sc = 0.0
            if q.pctChg >= 5.0 && (q.volumeRatio ?? 1.5) >= 1.5 {
                alertType = "放量急拉"
                reason = String(format: "涨幅 %+.2f%%，成交额 %.1f 亿", q.pctChg, q.amount / 1e8)
                sc = min(95.0, 65.0 + q.pctChg * 2.5)
            } else if q.pctChg >= 2.5 && q.pctChg <= 6.0 && (q.turnover ?? 5.0) >= 3.0 {
                alertType = "强势异动"
                reason = String(format: "温和放量 %+.2f%%", q.pctChg)
                sc = 62.0 + q.pctChg * 2.0
            }

            if !alertType.isEmpty {
                out.append(IntradayAlertItem(
                    id: Int64(out.count + 1),
                    tradeDate: td, ts: ts, phase: st.phase.rawValue,
                    code: q.code, name: q.name, price: q.price, pctChg: q.pctChg,
                    alertType: alertType, score: (sc * 10.0).rounded() / 10.0,
                    reason: reason, source: spotRes.source, dataStatus: statusLabel
                ))
            }
        }

        let topAlerts = Array(out.sorted { $0.score > $1.score }.prefix(15))
        if !simTest && !topAlerts.isEmpty {
            try? db.transaction { exec in
                for a in topAlerts {
                    try exec(
                        "INSERT INTO intraday_alerts(trade_date,ts,phase,code,name,price,pct_chg,alert_type,score,reason,source,data_status) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                        [.text(a.tradeDate), .text(a.ts), .text(a.phase), .text(a.code), .text(a.name),
                         .double(a.price), .double(a.pctChg), .text(a.alertType), .double(a.score),
                         .text(a.reason), .text(a.source), .text(a.dataStatus)]
                    )
                }
            }
        }
        return (true, false, topAlerts, "扫描完成：发现 \(topAlerts.count) 条异动（\(statusLabel)）")
    }

    public func recentAlerts(limit: Int = 30) -> [IntradayAlertItem] {
        guard let rows = try? db.query("SELECT * FROM intraday_alerts ORDER BY id DESC LIMIT ?", params: [.int(Int64(limit))]) else {
            return []
        }
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64, let code = r["code"] as? String else { return nil }
            return IntradayAlertItem(
                id: id,
                tradeDate: (r["trade_date"] as? String) ?? "",
                ts: (r["ts"] as? String) ?? "",
                phase: (r["phase"] as? String) ?? "",
                code: code,
                name: (r["name"] as? String) ?? "",
                price: (r["price"] as? Double) ?? 0.0,
                pctChg: (r["pct_chg"] as? Double) ?? 0.0,
                alertType: (r["alert_type"] as? String) ?? "",
                score: (r["score"] as? Double) ?? 0.0,
                reason: (r["reason"] as? String) ?? "",
                source: (r["source"] as? String) ?? "",
                dataStatus: (r["data_status"] as? String) ?? ""
            )
        }
    }
}
