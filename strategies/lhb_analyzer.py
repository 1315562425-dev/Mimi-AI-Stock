"""龙虎榜数据接入、席位深度分析与历史追踪（Stage 3）。"""
from __future__ import annotations

import json

import pandas as pd

from data.repository import MarketRepository
from database.db import Database, now_str


class LHBAnalyzer:
    def __init__(self, repo: MarketRepository, db: Database):
        self.repo = repo
        self.db = db

    def fetch_and_save(self, trade_date: str | None = None) -> dict:
        trade_date = trade_date or self.repo.last_completed_trading_day()
        res = self.repo.lhb(trade_date)
        if not res.ok or res.empty:
            return {"ok": False, "trade_date": trade_date, "df": pd.DataFrame(),
                    "source": res.source, "fetched_at": res.fetched_at,
                    "error": res.error or f"{trade_date} 暂无龙虎榜数据（可能尚未公布或非交易日）"}

        df = res.df.copy()
        df["trade_date"] = pd.to_datetime(df["date"]).dt.strftime("%Y-%m-%d") if "date" in df.columns else trade_date
        with self.db.transaction() as c:
            for _, r in df.iterrows():
                td = str(r["trade_date"])
                code = str(r["code"]).zfill(6)
                exists = c.execute("SELECT 1 FROM lhb_history WHERE trade_date=? AND code=?", (td, code)).fetchone()
                if exists:
                    continue
                c.execute(
                    "INSERT INTO lhb_history(trade_date,code,name,close,pct_chg,amount,buy_amt,sell_amt,net_buy,"
                    "reason,comment,data_source,fetched_at,track_status) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        td, code, str(r.get("name", "")),
                        _f(r.get("close")), _f(r.get("pct_chg")), _f(r.get("amount")),
                        _f(r.get("buy_amt")), _f(r.get("sell_amt")), _f(r.get("net_buy")),
                        str(r.get("reason", "") or ""), str(r.get("comment", "") or ""),
                        res.source, res.fetched_at, "pending",
                    ),
                )
        return {"ok": True, "trade_date": trade_date, "df": df, "source": res.source,
                "fetched_at": res.fetched_at, "error": ""}

    def analyze_stock_seats(self, code: str, trade_date: str, name: str = "") -> dict:
        """拉取真实买入/卖出前五席位并给出客观分析结论（偏积极/分歧较大/偏谨慎）。"""
        code = str(code).zfill(6)
        b_res = self.repo.lhb_stock_seats(code, trade_date, flag="买入")
        s_res = self.repo.lhb_stock_seats(code, trade_date, flag="卖出")
        if not b_res.ok and not s_res.ok:
            return {"ok": False, "error": f"席位数据获取失败: {b_res.error or s_res.error}",
                    "buy_seats": pd.DataFrame(), "sell_seats": pd.DataFrame()}

        bdf = b_res.df if b_res.ok else pd.DataFrame()
        sdf = s_res.df if s_res.ok else pd.DataFrame()

        tot_buy = float(bdf["buy_amt"].fillna(0).sum()) if not bdf.empty else 0.0
        tot_sell = float(sdf["sell_amt"].fillna(0).sum()) if not sdf.empty else 0.0
        net = tot_buy - tot_sell

        inst_buy_df = bdf[bdf["seat_name"].astype(str).str.contains("机构专用", na=False)] if not bdf.empty else pd.DataFrame()
        inst_sell_df = sdf[sdf["seat_name"].astype(str).str.contains("机构专用", na=False)] if not sdf.empty else pd.DataFrame()
        inst_buy_amt = float(inst_buy_df["buy_amt"].fillna(0).sum()) if not inst_buy_df.empty else 0.0
        inst_sell_amt = float(inst_sell_df["sell_amt"].fillna(0).sum()) if not inst_sell_df.empty else 0.0
        inst_net = inst_buy_amt - inst_sell_amt
        inst_buy_cnt = len(inst_buy_df)
        inst_sell_cnt = len(inst_sell_df)

        top1_ratio = (float(bdf["buy_amt"].iloc[0]) / tot_buy * 100) if (not bdf.empty and tot_buy > 0) else 0.0
        conc_high = top1_ratio >= 45.0
        divergence = (inst_buy_cnt > 0 and inst_sell_cnt > 0) or (tot_buy > 0 and tot_sell > 0 and abs(net) / max(tot_buy, tot_sell) < 0.15)

        if inst_net > 0 and inst_buy_cnt >= 2 and net > 0 and not conc_high:
            conclusion = "偏积极"
        elif divergence or conc_high or (inst_net < 0 and net > 0):
            conclusion = "分歧较大"
        elif net < 0 or inst_net < -1e7:
            conclusion = "偏谨慎"
        else:
            conclusion = "偏积极" if net > 0 else "偏谨慎"

        lines = [
            f"【{code} {name} ({trade_date}) 龙虎榜席位客观分析】结论：{conclusion}",
            f"- 真实数据源：{b_res.source} | 获取时间：{b_res.fetched_at}",
            f"- 买卖力量对比：前五买入 {tot_buy/1e4:.2f} 万元 vs 前五卖出 {tot_sell/1e4:.2f} 万元，净买入 {net/1e4:+.2f} 万元。",
            f"- 机构席位：买入机构 {inst_buy_cnt} 家（{inst_buy_amt/1e4:.2f} 万元），卖出机构 {inst_sell_cnt} 家（{inst_sell_amt/1e4:.2f} 万元），机构净额 {inst_net/1e4:+.2f} 万元。",
            f"- 买入集中度：买一席位占比 {top1_ratio:.1f}%（{'集中度偏高，次日存在单席位砸盘风险' if conc_high else '分布相对均衡'}）。",
        ]
        if inst_buy_cnt >= 2:
            lines.append(f"- 机构共振：存在 {inst_buy_cnt} 家机构共同买入，资金合力相对较强。")
        if divergence:
            lines.append("- 多空分歧：买卖双方或机构席位同时出现明显博弈，次日波动可能加大。")
        lines.append("- 风险提示：龙虎榜净买入不等于次日必然上涨，需结合次日竞价承接、量价配合及止损纪律判断。")
        analysis_text = "\n".join(lines)

        self.db.execute(
            "UPDATE lhb_history SET buy_seats=?, sell_seats=?, inst_net=?, conclusion=?, analysis_text=? "
            "WHERE trade_date=? AND code=?",
            (
                bdf.to_json(orient="records", force_ascii=False) if not bdf.empty else "[]",
                sdf.to_json(orient="records", force_ascii=False) if not sdf.empty else "[]",
                round(inst_net, 2), conclusion, analysis_text, trade_date, code,
            ),
        )
        return {
            "ok": True, "conclusion": conclusion, "analysis_text": analysis_text,
            "buy_seats": bdf, "sell_seats": sdf, "inst_net": inst_net,
            "source": b_res.source, "fetched_at": b_res.fetched_at,
        }

    def track_history(self, limit: int = 80) -> dict:
        rows = self.db.query(
            "SELECT * FROM lhb_history WHERE track_status='pending' ORDER BY trade_date DESC LIMIT ?", (limit,)
        )
        latest_td = self.repo.last_completed_trading_day()
        updated = 0
        for r in rows:
            td = r["trade_date"]
            if td >= latest_td:
                continue
            hist = self.repo.get_hist(r["code"], days=40, start=td)
            if hist.empty:
                continue
            after = hist[hist["date"] > td].sort_values("date").head(5).reset_index(drop=True)
            if after.empty:
                continue
            base = float(r["close"] or 0)
            if base <= 0:
                continue
            r1 = round((float(after.iloc[0]["close"]) / base - 1) * 100, 2) if len(after) >= 1 else None
            r3 = round((float(after.iloc[2]["close"]) / base - 1) * 100, 2) if len(after) >= 3 else None
            r5 = round((float(after.iloc[4]["close"]) / base - 1) * 100, 2) if len(after) >= 5 else None
            st = "completed" if len(after) >= 5 else "pending"
            self.db.execute(
                "UPDATE lhb_history SET ret_1d=?, ret_3d=?, ret_5d=?, track_status=? WHERE id=?",
                (r1, r3, r5, st, r["id"]),
            )
            updated += 1
        return {"checked": len(rows), "updated": updated}

    def query_history(self, code: str = "", reason: str = "", trade_date: str = "") -> pd.DataFrame:
        sql = "SELECT * FROM lhb_history WHERE 1=1"
        params = []
        if code:
            sql += " AND (code LIKE ? OR name LIKE ?)"
            params.extend([f"%{code}%", f"%{code}%"])
        if reason:
            sql += " AND reason LIKE ?"
            params.append(f"%{reason}%")
        if trade_date:
            sql += " AND trade_date=?"
            params.append(trade_date)
        sql += " ORDER BY trade_date DESC, net_buy DESC LIMIT 300"
        return self.db.query_df(sql, tuple(params))


def _f(v):
    try:
        return None if pd.isna(v) else float(v)
    except (TypeError, ValueError):
        return None
