import Foundation

public struct LHBHistoryRecord: Identifiable, Equatable {
    public let id: Int64
    public let tradeDate: String
    public let code: String
    public let name: String
    public let close: Double
    public let pctChg: Double
    public let netBuy: Double
    public let reason: String
    public let conclusion: String
}

/// 龙虎榜与营业部席位分析（对应 strategies/lhb_analyzer.py）
public final class LHBAnalyzerService {
    private let db: MimiDatabase
    private let session: URLSession

    public init(db: MimiDatabase, session: URLSession = .shared) {
        self.db = db
        self.session = session
    }

    public func fetchLatest() async -> (ok: Bool, items: [LHBHistoryRecord], error: String) {
        guard let url = URL(string: "https://datacenter-web.eastmoney.com/api/data/v1/get?sortColumns=TRADE_DATE,BILLBOARD_NET_AMT&sortTypes=-1,-1&pageSize=30&pageNumber=1&reportName=RPT_DAILYBILLBOARD_DETAILSNEW&columns=SECURITY_CODE,SECURITY_NAME_ABBR,TRADE_DATE,CLOSE_PRICE,CHANGE_RATE,BILLBOARD_NET_AMT,EXPLANATION") else {
            return (false, [], "URL 构造失败")
        }
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, _) = try await session.data(for: req)
            let items = try Self.parseEastmoneyLHB(data: data)
            let nowStr = MimiDatabase.nowString()
            try? db.transaction { exec in
                for item in items {
                    try exec(
                        "INSERT OR IGNORE INTO lhb_history(trade_date,code,name,close,pct_chg,net_buy,reason,conclusion,data_source,fetched_at) VALUES(?,?,?,?,?,?,?,?,?,?)",
                        [.text(item.tradeDate), .text(item.code), .text(item.name),
                         .double(item.close), .double(item.pctChg), .double(item.netBuy),
                         .text(item.reason), .text(item.conclusion), .text("eastmoney"), .text(nowStr)]
                    )
                }
            }
            return (true, items, "")
        } catch {
            return (false, queryHistory(), "龙虎榜拉取失败：\(error.localizedDescription)")
        }
    }

    public static func parseEastmoneyLHB(data: Data) throws -> [LHBHistoryRecord] {
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let rows = (obj?["result"] as? [String: Any])?["data"] as? [[String: Any]] ?? []
        var out: [LHBHistoryRecord] = []
        for (idx, r) in rows.enumerated() {
            let code = MarketRules.normalizeCode(String(describing: r["SECURITY_CODE"] ?? ""))
            guard code.count == 6 else { continue }
            let rawDate = String(describing: r["TRADE_DATE"] ?? "").prefix(10)
            let netBuy = (r["BILLBOARD_NET_AMT"] as? Double) ?? 0.0
            let conclusion: String = netBuy > 1e7 ? "偏积极" : (netBuy < -1e7 ? "偏谨慎" : "分歧较大")
            out.append(LHBHistoryRecord(
                id: Int64(idx + 1),
                tradeDate: String(rawDate),
                code: code,
                name: String(describing: r["SECURITY_NAME_ABBR"] ?? ""),
                close: (r["CLOSE_PRICE"] as? Double) ?? 0.0,
                pctChg: (r["CHANGE_RATE"] as? Double) ?? 0.0,
                netBuy: netBuy,
                reason: String(describing: r["EXPLANATION"] ?? ""),
                conclusion: conclusion
            ))
        }
        return out
    }

    public func queryHistory(limit: Int = 50) -> [LHBHistoryRecord] {
        guard let rows = try? db.query("SELECT * FROM lhb_history ORDER BY trade_date DESC, net_buy DESC LIMIT ?", params: [.int(Int64(limit))]) else {
            return []
        }
        return rows.compactMap { r in
            guard let id = r["id"] as? Int64, let code = r["code"] as? String else { return nil }
            return LHBHistoryRecord(
                id: id,
                tradeDate: (r["trade_date"] as? String) ?? "",
                code: code,
                name: (r["name"] as? String) ?? "",
                close: (r["close"] as? Double) ?? 0.0,
                pctChg: (r["pct_chg"] as? Double) ?? 0.0,
                netBuy: (r["net_buy"] as? Double) ?? 0.0,
                reason: (r["reason"] as? String) ?? "",
                conclusion: (r["conclusion"] as? String) ?? ""
            )
        }
    }
}
