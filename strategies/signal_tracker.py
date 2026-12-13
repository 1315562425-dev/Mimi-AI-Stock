"""历史信号追踪引擎（Stage 4）。

功能：
1. 每日收盘自动保存前 20 只候选信号到 signal_history 表。
2. 基于真实历史日线自动追踪入选后第 1、3、5 个交易日表现、期间最大涨幅/回撤、止盈止损触发、涨跌停/停牌及买入区间合理性。
3. 行情缺失时明确标记 track_status='missing'，绝不编造收益。
"""
from __future__ import annotations

import json

import pandas as pd

from core.market_rules import is_limit_down, is_limit_up
from data.repository import MarketRepository
from database.db import Database, now_str


class SignalTracker:
    def __init__(self, repo: MarketRepository, db: Database):
        self.repo = repo
        self.db = db

    def save_daily_signals(self, candidates_df: pd.DataFrame, strategy_ver: str = "v2.0", top_n: int = 20) -> int:
        if candidates_df is None or candidates_df.empty:
            return 0
        top = candidates_df.head(top_n)
        ts = now_str()
        saved = 0
        with self.db.transaction() as c:
            for _, r in top.iterrows():
                td = str(r["trade_date"])
                code = str(r["code"]).zfill(6)
                exists = c.execute("SELECT 1 FROM signal_history WHERE trade_date=? AND code=?", (td, code)).fetchone()
                if exists:
                    continue
                sub = r.get("sub_scores")
                sub_s = json.dumps(sub, ensure_ascii=False) if isinstance(sub, dict) else str(sub or "{}")
                c.execute(
                    "INSERT INTO signal_history(trade_date,code,name,sector,rank,score,sub_scores,price,amount,pct_chg,"
                    "entry_low,entry_high,stop_loss,take_profit,hold_days,reason,risk_hint,no_buy_reason,"
                    "strategy_ver,data_source,data_time,created_at,track_status) "
                    "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        td, code, str(r.get("name", "")), str(r.get("sector", "") or ""),
                        int(r.get("rank", 0) or 0), float(r.get("score", 0) or 0), sub_s,
                        float(r.get("close", 0) or 0), float(r.get("amount", 0) or 0), float(r.get("pct_chg", 0) or 0),
                        float(r.get("entry_low", 0) or 0), float(r.get("entry_high", 0) or 0),
                        float(r.get("stop_loss", 0) or 0), float(r.get("take_profit", 0) or 0),
                        5, str(r.get("reasons", "") or ""), str(r.get("risk_hint", "") or ""),
                        str(r.get("no_buy_reason", "") or ""), strategy_ver,
                        str(r.get("data_source", "") or ""), str(r.get("data_time", "") or ""), ts, "pending",
                    ),
                )
                saved += 1
        return saved

    def track_pending_signals(self, limit: int = 100) -> dict:
        rows = self.db.query(
            "SELECT * FROM signal_history WHERE track_status IN ('pending', 'partial') ORDER BY trade_date DESC LIMIT ?",
            (limit,),
        )
        updated = 0
        missing = 0
        latest_td = self.repo.last_completed_trading_day()

        for sig in rows:
            td = sig["trade_date"]
            code = sig["code"]
            if td >= latest_td:
                continue  # 尚未产生后续交易日

            hist = self.repo.get_hist(code, days=60, start=td)
            if hist.empty:
                self.db.execute("UPDATE signal_history SET track_status='missing', tracked_at=? WHERE id=?",
                                (now_str(), sig["id"]))
                missing += 1
                continue

            hist = hist.sort_values("date").reset_index(drop=True)
            hist["prev_close"] = hist["close"].shift(1)
            after = hist[hist["date"] > td].head(5).reset_index(drop=True)
            if after.empty:
                elapsed = self.repo.trading_days_between(td, latest_td)
                if elapsed >= 1:
                    self.db.execute("UPDATE signal_history SET track_status='missing', tracked_at=? WHERE id=?",
                                    (now_str(), sig["id"]))
                    missing += 1
                continue

            base_p = float(sig["price"])
            if base_p <= 0:
                continue

            ret_1d = round((float(after.iloc[0]["close"]) / base_p - 1) * 100, 2) if len(after) >= 1 else None
            ret_3d = round((float(after.iloc[2]["close"]) / base_p - 1) * 100, 2) if len(after) >= 3 else None
            ret_5d = round((float(after.iloc[4]["close"]) / base_p - 1) * 100, 2) if len(after) >= 5 else None

            max_high = float(after["high"].max())
            min_low = float(after["low"].min())
            max_gain = round((max_high / base_p - 1) * 100, 2)
            max_dd = round((min_low / base_p - 1) * 100, 2)

            hit_tp = int(sig["take_profit"] and max_high >= float(sig["take_profit"]))
            hit_sl = int(sig["stop_loss"] and min_low <= float(sig["stop_loss"]))

            lu_cnt = 0
            ld_cnt = 0
            for _, b in after.iterrows():
                pc = float(b["prev_close"]) if not pd.isna(b["prev_close"]) else base_p
                if is_limit_up(float(b["close"]), pc, code, sig["name"]):
                    lu_cnt += 1
                if is_limit_down(float(b["close"]), pc, code, sig["name"]):
                    ld_cnt += 1

            # 买入参考区间合理性：次日开盘价 <= entry_high 且次日未开盘涨停
            d1 = after.iloc[0]
            d1_pc = float(d1["prev_close"]) if not pd.isna(d1["prev_close"]) else base_p
            entry_valid = int(
                float(d1["open"]) <= float(sig["entry_high"] or base_p * 1.02)
                and not is_limit_up(float(d1["open"]), d1_pc, code, sig["name"])
            )

            expected_days = min(5, self.repo.trading_days_between(td, latest_td))
            susp_days = max(0, expected_days - len(after))
            status = "completed" if len(after) >= 5 else "partial"

            self.db.execute(
                "UPDATE signal_history SET ret_1d=?, ret_3d=?, ret_5d=?, max_gain_5d=?, max_dd_5d=?, "
                "hit_tp=?, hit_sl=?, hit_limit_up=?, hit_limit_down=?, suspended_days=?, "
                "entry_valid=?, track_status=?, tracked_at=? WHERE id=?",
                (ret_1d, ret_3d, ret_5d, max_gain, max_dd, hit_tp, hit_sl, lu_cnt, ld_cnt,
                 susp_days, entry_valid, status, now_str(), sig["id"]),
            )
            updated += 1

        return {"checked": len(rows), "updated": updated, "missing": missing}

    def query_history(self, days: int | None = None, limit: int = 300) -> pd.DataFrame:
        if days:
            cutoff = (pd.Timestamp.now() - pd.Timedelta(days=days)).strftime("%Y-%m-%d")
            return self.db.query_df(
                "SELECT * FROM signal_history WHERE trade_date>=? ORDER BY trade_date DESC, rank LIMIT ?",
                (cutoff, limit),
            )
        return self.db.query_df("SELECT * FROM signal_history ORDER BY trade_date DESC, rank LIMIT ?", (limit,))
