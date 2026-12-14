import Foundation

public struct DBHealthReport: Equatable {
    public let integrityOk: Bool
    public let integrityMessage: String
    public let duplicateTradeCount: Int
    public let duplicateDetail: String
    public let totalTables: Int
    public let checkedAt: String
}

public struct OperationLogEntry: Identifiable, Equatable {
    public let id: Int64
    public let ts: String
    public let level: String
    public let message: String
}

/// 数据管理中心服务：CSV 导出、数据库完整性检查、重复记录检查与操作日志查询
public enum DataManagementService {

    private static func csvEscape(_ raw: String) -> String {
        let s = raw.replacingOccurrences(of: "\"", with: "\"\"")
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"\(s)\""
        }
        return s
    }

    public static func exportTradesCSV(db: MimiDatabase, accountType: TradeAccountType? = nil) -> String {
        let ledger = TradeLedgerService(db: db)
        let records: [TradeLedgerRecord]
        if let acct = accountType {
            records = ledger.fetchRecords(accountType: acct, includeDeleted: false)
        } else {
            records = ledger.fetchRecords(accountType: .live, includeDeleted: false)
                + ledger.fetchRecords(accountType: .paper, includeDeleted: false)
        }
        var lines = ["ID,账户,代码,名称,方向,日期,时间,价格,数量,金额,总费用,实现盈亏,理由,备注"]
        for r in records {
            let row = [
                "\(r.id)",
                r.accountType.displayName,
                r.code,
                csvEscape(r.name),
                r.side.displayName,
                r.tradeDate,
                r.tradeTime,
                String(format: "%.2f", r.price),
                "\(r.qty)",
                String(format: "%.2f", r.amount),
                String(format: "%.2f", r.totalFees),
                String(format: "%.2f", r.realizedPnl),
                csvEscape(r.reason),
                csvEscape(r.notes)
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n")
    }

    public static func exportJointReportsCSV(db: MimiDatabase) -> String {
        let rows = (try? db.query("SELECT * FROM joint_research_reports ORDER BY id DESC LIMIT 200")) ?? []
        var lines = ["ID,交易日,代码,名称,研究模式,启用模型,裁决模型,最终裁决,总Token,费用USD,数据来源,数据时间"]
        for r in rows {
            let row = [
                "\((r["id"] as? Int64) ?? 0)",
                csvEscape((r["trade_date"] as? String) ?? ""),
                csvEscape((r["code"] as? String) ?? ""),
                csvEscape((r["name"] as? String) ?? ""),
                csvEscape((r["research_mode"] as? String) ?? ""),
                csvEscape((r["enabled_models"] as? String) ?? ""),
                csvEscape((r["judge_model"] as? String) ?? ""),
                csvEscape((r["verdict"] as? String) ?? ""),
                "\((r["total_tokens"] as? Int64) ?? 0)",
                String(format: "%.6f", (r["total_cost_usd"] as? Double) ?? 0.0),
                csvEscape((r["data_source"] as? String) ?? ""),
                csvEscape((r["data_timestamp"] as? String) ?? "")
            ].joined(separator: ",")
            lines.append(row)
        }
        return lines.joined(separator: "\n")
    }

    public static func checkDatabaseHealth(db: MimiDatabase) -> DBHealthReport {
        let integrityRows = (try? db.query("PRAGMA integrity_check")) ?? []
        let msg = (integrityRows.first?.values.first as? String) ?? "unknown"
        let ok = msg.lowercased() == "ok"

        let dupRows = (try? db.query(
            """
            SELECT account_type, code, side, trade_date, trade_time, price, qty, COUNT(*) AS cnt
            FROM trade_ledger_v2
            WHERE is_deleted=0
            GROUP BY account_type, code, side, trade_date, trade_time, price, qty
            HAVING cnt > 1
            """
        )) ?? []
        let dupCnt = dupRows.count
        let dupDetail = dupCnt == 0
            ? "未发现重复成交记录"
            : "检测到 \(dupCnt) 组疑似重复成交记录，请在成交记录中核对"
        let tableCnt = (try? db.listTables().count) ?? 0

        return DBHealthReport(
            integrityOk: ok,
            integrityMessage: ok ? "SQLite integrity_check: ok" : msg,
            duplicateTradeCount: dupCnt,
            duplicateDetail: dupDetail,
            totalTables: tableCnt,
            checkedAt: MimiDatabase.nowString()
        )
    }

    public static func fetchOperationLogs(db: MimiDatabase, limit: Int = 50) -> [OperationLogEntry] {
        let rows = (try? db.query("SELECT * FROM events ORDER BY id DESC LIMIT ?", params: [.int(Int64(limit))])) ?? []
        return rows.map { r in
            OperationLogEntry(
                id: (r["id"] as? Int64) ?? 0,
                ts: (r["ts"] as? String) ?? "",
                level: (r["level"] as? String) ?? "INFO",
                message: (r["message"] as? String) ?? ""
            )
        }
    }
}
