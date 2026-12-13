import Foundation

/// 阶段四：每日收盘复盘与明日观察计划（支持去重、收盘后补做检查、每日最多 1 次自动 DeepSeek 复盘）
public final class DailyReviewService {
    private let db: MimiDatabase
    private let repo: MarketRepository
    private let paper: PaperTradingEngine

    public init(db: MimiDatabase, repo: MarketRepository, paper: PaperTradingEngine) {
        self.db = db
        self.repo = repo
        self.paper = paper
    }

    public func hasReview(for tradeDate: String) -> Bool {
        let rows = (try? db.query("SELECT 1 FROM reports WHERE trade_date=? LIMIT 1", params: [.text(tradeDate)])) ?? []
        return !rows.isEmpty
    }

    public func generate(tradeDate: String? = nil, regime: MarketRegimeAssessment? = nil) -> String {
        let td = tradeDate ?? repo.lastCompletedTradingDay()
        let summary = paper.recordEquitySnapshot(date: td)
        let positions = paper.listPositions()
        let trades = paper.listTrades()
        let buysToday = trades.filter { $0.buyDate == td }
        let sellsToday = trades.filter { $0.sellDate == td }
        let holdings = (try? db.query("SELECT code,name,cost_price,qty,stop_loss,take_profit1 FROM user_holdings WHERE status='open'")) ?? []

        let cands = (try? db.query("SELECT code,name,score,pct_chg,signal,details FROM candidates WHERE trade_date=? ORDER BY score DESC LIMIT 12", params: [.text(td)])) ?? []
        let formalCands = cands.filter { (($0["score"] as? Double) ?? 0.0) >= 80.0 }
        let backupCands = cands.filter {
            let sc = ($0["score"] as? Double) ?? 0.0
            return sc >= 75.0 && sc < 80.0
        }
        let secs = (try? db.query("SELECT rank,name,pct_chg,strength FROM sector_rank WHERE trade_date=? AND kind='industry' ORDER BY rank LIMIT 5", params: [.text(td)])) ?? []
        let failedSigs = (try? db.query("SELECT code,name,score,ret_5d,reason FROM signal_history WHERE ret_5d < 0 ORDER BY trade_date DESC LIMIT 5")) ?? []

        var lines: [String] = []
        lines.append("# 咪咪 AI 选股每日复盘报告 (\(td))")
        lines.append("")
        lines.append("## 1. 今日大盘环境与市场风险")
        if let reg = regime {
            lines.append("- 市场建议：\(reg.advice) | 风险等级：\(reg.riskLevel)")
            lines.append("- 环境依据：\(reg.reason)")
        } else {
            lines.append("- 交易日期：\(td) | 模拟账户净值：\(String(format: "%.2f", summary.total)) 元")
        }
        lines.append("")

        lines.append("## 2. 强势行业板块 (Top 5)")
        if secs.isEmpty {
            lines.append("- 暂无当日板块数据（请先执行全市场扫描）")
        } else {
            for s in secs {
                let name = (s["name"] as? String) ?? ""
                let pct = (s["pct_chg"] as? Double) ?? 0.0
                let str = (s["strength"] as? Double) ?? 0.0
                lines.append(String(format: "- %@：%+.2f%%（强度 %.1f）", name, pct, str))
            }
        }
        lines.append("")

        lines.append("## 3. 今日正式精选表现 (≥80分)")
        if formalCands.isEmpty {
            lines.append("- 今日无 80 分以上正式精选，按风控规则保持空仓观察。")
        } else {
            for c in formalCands.prefix(5) {
                let code = (c["code"] as? String) ?? ""
                let name = (c["name"] as? String) ?? ""
                let sc = (c["score"] as? Double) ?? 0.0
                let pct = (c["pct_chg"] as? Double) ?? 0.0
                lines.append(String(format: "- %@ %@：%.1f分（%+.2f%%）", code, name, sc, pct))
            }
        }
        lines.append("")

        lines.append("## 4. 今日候补观察股表现 (75~79分)")
        if backupCands.isEmpty {
            lines.append("- 今日无 75~79 分候补观察股")
        } else {
            for c in backupCands.prefix(5) {
                let code = (c["code"] as? String) ?? ""
                let name = (c["name"] as? String) ?? ""
                let sc = (c["score"] as? Double) ?? 0.0
                let pct = (c["pct_chg"] as? Double) ?? 0.0
                lines.append(String(format: "- %@ %@：%.1f分（%+.2f%%）[未达80分]", code, name, sc, pct))
            }
        }
        lines.append("")

        lines.append("## 5. 模拟账户、持仓盈亏与交易计划执行")
        lines.append(String(format: "- 总资产：%.2f 元 | 可用：%.2f 元 | 累计收益：%+.2f%% | 胜率：%.1f%% | 最大回撤：%.2f%%",
                            summary.total, summary.cash, summary.cumReturnPct, summary.winRatePct, summary.maxDrawdownPct))
        lines.append("- 今日模拟买入：\(buysToday.count) 笔 | 卖出：\(sellsToday.count) 笔 | 模拟持仓：\(positions.count) 只 | 个人持仓：\(holdings.count) 只")
        lines.append("")

        lines.append("## 6. 近期失败信号回顾")
        if failedSigs.isEmpty {
            lines.append("- 暂无已结算亏损信号")
        } else {
            for fs in failedSigs {
                let code = (fs["code"] as? String) ?? ""
                let name = (fs["name"] as? String) ?? ""
                let r5 = (fs["ret_5d"] as? Double) ?? 0.0
                let reason = (fs["reason"] as? String) ?? ""
                lines.append(String(format: "- %@ %@：5日 %+.2f%%（原依据：%@）", code, name, r5, String(reason.prefix(36))))
            }
        }
        lines.append("")

        lines.append("## 7. 明日观察计划（仅限 ≥80 分正式精选）")
        if formalCands.isEmpty {
            lines.append("- 明日观察名单：空仓观察（今日无 ≥80 分标的，严禁降标凑数）。")
        } else {
            for c in formalCands.prefix(5) {
                let code = (c["code"] as? String) ?? ""
                let name = (c["name"] as? String) ?? ""
                let detailsStr = (c["details"] as? String) ?? "{}"
                let dObj = (detailsStr.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
                let el = (dObj["entry_low"] as? Double) ?? 0.0
                let eh = (dObj["entry_high"] as? Double) ?? 0.0
                let sl = (dObj["stop_loss"] as? Double) ?? 0.0
                let tp = (dObj["take_profit"] as? Double) ?? 0.0
                lines.append(String(format: "- %@ %@：买入区间 %.2f~%.2f | 止损 %.2f | 止盈 %.2f | 等待放量回踩确认", code, name, el, eh, sl, tp))
            }
        }
        lines.append("")
        lines.append("注：iOS 后台任务由系统调度，若盘后未在后台执行，将在下次打开 App 时自动补做检查。")

        let content = lines.joined(separator: "\n")
        let summaryStr = String(format: "总资产%.0f | 收益%+.2f%% | 精选%d只", summary.total, summary.cumReturnPct, formalCands.count)
        try? db.execute(
            "INSERT OR REPLACE INTO reports(trade_date,content,summary,created_at) VALUES(?,?,?,?)",
            params: [.text(td), .text(content), .text(summaryStr), .text(MimiDatabase.nowString())]
        )
        return content
    }

    /// 打开 App 后补做检查：若今日为交易日且已过 15:10 且尚未生成复盘，自动生成一次（去重）
    public func checkAndCatchUp(now: Date = Date(), regime: MarketRegimeAssessment? = nil) -> (generated: Bool, content: String?) {
        let fDate = DateFormatter()
        fDate.dateFormat = "yyyy-MM-dd"
        fDate.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let today = fDate.string(from: now)

        let fHM = DateFormatter()
        fHM.dateFormat = "HH:mm"
        fHM.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let hm = fHM.string(from: now)

        guard repo.isTradingDay(date: today), hm >= "15:10" else {
            return (false, nil)
        }
        if hasReview(for: today) {
            return (false, latestReport())
        }
        let txt = generate(tradeDate: today, regime: regime)
        return (true, txt)
    }

    /// 每日最多 1 次自动 DeepSeek 复盘（严格通过 DeepSeekService 的并发/预算锁）
    public func autoSummarizeWithDeepSeekIfNeeded(tradeDate: String, markdown: String, deepSeek: DeepSeekService) async -> (called: Bool, text: String) {
        let kvKey = "daily_review_ds_auto_\(tradeDate)"
        if let existing = try? db.getKV(kvKey), !existing.isEmpty {
            return (false, existing)
        }
        guard deepSeek.hasAPIKey() else {
            return (false, "")
        }
        let res = await deepSeek.summarizeDailyReview(markdown: markdown)
        if res.ok {
            try? db.setKV(kvKey, value: res.text)
            return (true, res.text)
        }
        return (false, res.text)
    }

    public func latestReport() -> String? {
        let rows = try? db.query("SELECT content FROM reports ORDER BY trade_date DESC LIMIT 1")
        return rows?.first?["content"] as? String
    }
}
