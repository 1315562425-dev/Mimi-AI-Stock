import Foundation

/// 12 项每日复盘与本地规则 AI 总结生成器（对应 reports/daily_review.py + ai/engine.py 规则引擎，严禁编造行情）
public final class DailyReviewService {
    private let db: MimiDatabase
    private let repo: MarketRepository
    private let paper: PaperTradingEngine

    public init(db: MimiDatabase, repo: MarketRepository, paper: PaperTradingEngine) {
        self.db = db
        self.repo = repo
        self.paper = paper
    }

    public func generate(tradeDate: String? = nil) -> String {
        let td = tradeDate ?? repo.lastCompletedTradingDay()
        let summary = paper.recordEquitySnapshot(date: td)
        let positions = paper.listPositions()
        let trades = paper.listTrades()
        let buysToday = trades.filter { $0.buyDate == td }
        let sellsToday = trades.filter { $0.sellDate == td }

        let cands = (try? db.query("SELECT code,name,score,pct_chg,signal FROM candidates WHERE trade_date=? ORDER BY rank LIMIT 10", params: [.text(td)])) ?? []
        let secs = (try? db.query("SELECT rank,name,pct_chg,strength FROM sector_rank WHERE trade_date=? AND kind='industry' ORDER BY rank LIMIT 5", params: [.text(td)])) ?? []

        var lines: [String] = []
        lines.append("# 咪咪 AI 选股每日复盘报告 (\(td))")
        lines.append("")
        lines.append("## 1. 模拟账户与风控总览")
        lines.append(String(format: "- 总资产：%.2f 元 | 可用：%.2f 元 | 市值：%.2f 元", summary.total, summary.cash, summary.marketValue))
        lines.append(String(format: "- 累计收益：%+.2f%% | 胜率：%.1f%% | 盈亏比：%.2f | 最大回撤：%.2f%%",
                            summary.cumReturnPct, summary.winRatePct, summary.profitFactor, summary.maxDrawdownPct))
        lines.append("- 风控规则：单笔风险 2% · T+1 · 100股整数倍 · 禁止真实下单")
        lines.append("")

        lines.append("## 2. 热点行业板块 (Top 5)")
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

        lines.append("## 3. 今日强势候选与观察名单")
        if cands.isEmpty {
            lines.append("- 暂无当日选股扫描结果")
        } else {
            for c in cands.prefix(5) {
                let code = (c["code"] as? String) ?? ""
                let name = (c["name"] as? String) ?? ""
                let sc = (c["score"] as? Double) ?? 0.0
                let pct = (c["pct_chg"] as? Double) ?? 0.0
                lines.append(String(format: "- %@ %@：%.1f分（%+.2f%%）", code, name, sc, pct))
            }
        }
        lines.append("")

        lines.append("## 4. 当日模拟成交与持仓")
        lines.append("- 今日买入：\(buysToday.count) 笔 | 今日卖出：\(sellsToday.count) 笔 | 当前持仓：\(positions.count) 只")
        lines.append("")

        lines.append("## 5. 本地规则 AI 复盘总结")
        if summary.drawdownPct >= 10.0 {
            lines.append("- [风控提示] 当前回撤偏高，建议严格执行空仓观察或仅轻仓参与 80 分以上高胜率标的。")
        } else {
            lines.append("- [纪律提示] 坚持目标 3~5 只、不达标空仓、严格执行 ATR 止损与 2R 止盈。")
        }

        let content = lines.joined(separator: "\n")
        let summaryStr = String(format: "总资产%.0f | 收益%+.2f%% | 持仓%d", summary.total, summary.cumReturnPct, positions.count)
        try? db.execute(
            "INSERT OR REPLACE INTO reports(trade_date,content,summary,created_at) VALUES(?,?,?,?)",
            params: [.text(td), .text(content), .text(summaryStr), .text(MimiDatabase.nowString())]
        )
        return content
    }

    public func latestReport() -> String? {
        let rows = try? db.query("SELECT content FROM reports ORDER BY trade_date DESC LIMIT 1")
        return rows?.first?["content"] as? String
    }
}
