"""每日复盘报告生成器（12 项完整复盘 + AI 总结 + Markdown 导出）。"""
from __future__ import annotations

import json

import pandas as pd

from ai.engine import AIAnalyzer
from config.settings import REPORT_DIR
from data.repository import MarketRepository
from database.db import Database, now_str
from trading.engine import PaperTradingEngine


class DailyReviewGenerator:
    def __init__(self, repo: MarketRepository, db: Database, trading: PaperTradingEngine, ai: AIAnalyzer):
        self.repo = repo
        self.db = db
        self.trading = trading
        self.ai = ai

    def generate(self, trade_date: str | None = None) -> dict:
        trade_date = trade_date or self.repo.last_completed_trading_day()
        summary = self.trading.record_equity_snapshot(trade_date)

        # 1. 大盘环境
        idx_res = self.repo.index_spot()
        idx_df = idx_res.df if idx_res.ok else pd.DataFrame()
        act_res = self.repo.market_activity()
        act = act_res.df.iloc[0].to_dict() if act_res.ok and not act_res.empty else {}

        # 2. 热点板块
        sec_df = self.db.query_df(
            "SELECT * FROM sector_rank WHERE trade_date=? AND kind='industry' ORDER BY rank LIMIT 10", (trade_date,))
        if sec_df.empty:
            sec_df = self.db.query_df(
                "SELECT * FROM sector_rank WHERE kind='industry' ORDER BY trade_date DESC, rank LIMIT 10")
        mkt = self.ai.analyze_market(idx_df, act, sec_df)

        # 3. 今日强势股排名
        cand_df = self.db.query_df("SELECT * FROM candidates WHERE trade_date=? ORDER BY rank LIMIT 10", (trade_date,))
        if cand_df.empty:
            cand_df = self.db.query_df("SELECT * FROM candidates ORDER BY trade_date DESC, rank LIMIT 10")

        # 4. 今日买入与卖出记录
        buys = self.db.query("SELECT * FROM trades WHERE buy_date=?", (trade_date,))
        sells = self.db.query("SELECT * FROM trades WHERE sell_date=?", (trade_date,))

        # 5. 当前持仓
        positions = self.db.query("SELECT * FROM positions ORDER BY buy_date, code")

        # 6~10. 当日收益、累计收益率、胜率、盈亏比、最大回撤
        eq_row = self.db.query_one("SELECT * FROM equity_curve WHERE date=?", (trade_date,)) or {}
        day_pnl = float(eq_row.get("day_pnl") or 0.0)

        # 11. AI 交易总结
        ai_review, ai_prov = self.ai.review_trades(trade_date, summary, sells)

        # 12. 下一交易日观察名单
        watchlist = cand_df[cand_df["signal"] == 1].head(5) if not cand_df.empty else pd.DataFrame()
        if watchlist.empty and not cand_df.empty:
            watchlist = cand_df.head(5)

        md = self._render_markdown(
            trade_date=trade_date,
            mkt=mkt,
            idx_df=idx_df,
            sec_df=sec_df,
            cand_df=cand_df,
            buys=buys,
            sells=sells,
            positions=positions,
            summary=summary,
            day_pnl=day_pnl,
            ai_review=ai_review,
            ai_prov=ai_prov,
            watchlist=watchlist,
        )

        REPORT_DIR.mkdir(parents=True, exist_ok=True)
        out_file = REPORT_DIR / f"review_{trade_date}.md"
        out_file.write_text(md, encoding="utf-8")

        self.db.execute(
            "INSERT OR REPLACE INTO reports(trade_date,content,summary,created_at) VALUES(?,?,?,?)",
            (trade_date, md, json.dumps({
                "total": summary["total"], "day_pnl": day_pnl,
                "cum_return": summary["cum_return"], "win_rate": summary["win_rate"],
                "profit_factor": summary["profit_factor"], "max_drawdown": summary["max_drawdown"],
            }, ensure_ascii=False), now_str()),
        )
        return {"trade_date": trade_date, "content": md, "file": str(out_file), "summary": summary}

    @staticmethod
    def _render_markdown(**kw) -> str:
        td = kw["trade_date"]
        s = kw["summary"]
        lines = [f"# 咪咪 AI 选股系统 每日复盘报告（{td}）\n"]

        lines.append("## 1. 今日大盘环境")
        lines.append(kw["mkt"]["text"] + "\n")
        if not kw["idx_df"].empty:
            for _, r in kw["idx_df"].iterrows():
                lines.append(f"- {r.get('name', r.get('code'))}: {r.get('price')} ({float(r.get('pct_chg') or 0):+.2f}%)")
            lines.append("")

        lines.append("## 2. 今日热点板块")
        if kw["sec_df"].empty:
            lines.append("- 暂无板块排名数据（请先运行板块分析）\n")
        else:
            for _, r in kw["sec_df"].head(8).iterrows():
                inflow = r.get("net_inflow")
                inf_s = f"{float(inflow)/1e8:+.2f}亿" if inflow is not None and not pd.isna(inflow) else "--"
                lines.append(f"- 第{int(r['rank'])}名 {r['name']}：涨跌 {float(r.get('pct_chg') or 0):+.2f}% | 资金 {inf_s} | 领涨 {r.get('leader','')}")
            lines.append("")

        lines.append("## 3. 今日强势股排名")
        if kw["cand_df"].empty:
            lines.append("- 暂无候选股数据（请先运行全市场选股）\n")
        else:
            for _, r in kw["cand_df"].head(10).iterrows():
                lines.append(f"- #{int(r['rank'])} {r['code']} {r['name']} | 评分 {r['score']} | 收盘 {r['close']} ({float(r.get('pct_chg') or 0):+.2f}%) | 板块 {r.get('sector') or '--'}")
            lines.append("")

        lines.append("## 4. 今日买入和卖出记录")
        if not kw["buys"] and not kw["sells"]:
            lines.append("- 今日无成交记录\n")
        else:
            for b in kw["buys"]:
                lines.append(f"- [买入] {b['code']} {b['name']} {b['qty']}股 @ {b['buy_price']} | 止损 {b['stop_loss']} | 止盈 {b['take_profit']} | {b.get('buy_reason','')}")
            for sl in kw["sells"]:
                lines.append(f"- [卖出] {sl['code']} {sl['name']} {sl['qty']}股 @ {sl['sell_price']} | 盈亏 {sl['pnl']:+.2f}元 ({sl['pnl_pct']:+.2f}%) | {sl.get('sell_reason','')}")
            lines.append("")

        lines.append("## 5. 当前持仓")
        if not kw["positions"]:
            lines.append("- 当前空仓\n")
        else:
            for p in kw["positions"]:
                lp = float(p["last_price"] or p["buy_price"])
                fpnl = (lp - float(p["cost_price"])) * int(p["qty"])
                lines.append(f"- {p['code']} {p['name']} | {p['qty']}股(可卖{p['avail_qty']}) | 成本 {p['cost_price']:.2f} 现价 {lp:.2f} | 浮盈 {fpnl:+.2f}元 | 持仓{p['hold_days']}日")
            lines.append("")

        lines.append("## 6~10. 账户绩效统计")
        lines.append(f"- 6. 当日收益：{kw['day_pnl']:+.2f} 元")
        lines.append(f"- 7. 累计收益率：{s['cum_return']:+.2f}%（总资产 {s['total']:.2f} 元，可用 {s['cash']:.2f} 元）")
        lines.append(f"- 8. 胜率：{s['win_rate']:.2f}%（已平仓 {s['trade_count']} 笔）")
        lines.append(f"- 9. 盈亏比：{s['profit_factor']:.2f}")
        lines.append(f"- 10. 最大回撤：{s['max_drawdown']:.2f}%\n")

        lines.append(f"## 11. AI 交易总结（引擎：{kw['ai_prov']}）")
        lines.append(kw["ai_review"] + "\n")

        lines.append("## 12. 下一交易日观察名单")
        if kw["watchlist"].empty:
            lines.append("- 暂无观察标的\n")
        else:
            for _, w in kw["watchlist"].iterrows():
                lines.append(f"- {w['code']} {w['name']}（评分 {w['score']}，现价 {w['close']}，板块 {w.get('sector') or '--'}）")
            lines.append("")

        return "\n".join(lines)
