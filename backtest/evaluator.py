"""策略效果评估引擎（Stage 5）。

严格区分三类收益统计，绝不混用：
1. 理论选股表现（signal_history 全部已追踪信号）
2. 按参考买入区间计算的模拟表现（仅统计次日可买入 entry_valid=1 的信号，含止盈止损与税费估算）
3. 模拟账户实际成交表现（trades 表真实模拟成交记录）
"""
from __future__ import annotations

import pandas as pd

from database.db import Database


class StrategyEvaluator:
    def __init__(self, db: Database):
        self.db = db

    def evaluate(self, days: int | None = None) -> dict:
        cutoff = (pd.Timestamp.now() - pd.Timedelta(days=days)).strftime("%Y-%m-%d") if days else ""
        if cutoff:
            sig_df = self.db.query_df("SELECT * FROM signal_history WHERE trade_date>=?", (cutoff,))
            intra_df = self.db.query_df("SELECT * FROM intraday_alerts WHERE trade_date>=?", (cutoff,))
            tr_df = self.db.query_df("SELECT * FROM trades WHERE status='closed' AND sell_date>=?", (cutoff,))
        else:
            sig_df = self.db.query_df("SELECT * FROM signal_history")
            intra_df = self.db.query_df("SELECT * FROM intraday_alerts")
            tr_df = self.db.query_df("SELECT * FROM trades WHERE status='closed'")

        # 1. 理论选股表现
        theo = self._calc_signal_stats(sig_df)

        # 2. 按参考买入价格计算的模拟表现（可买入信号 + 止盈止损约束 + 约 0.25% 双边税费滑点）
        planned = self._calc_planned_sim(sig_df)

        # 3. 模拟账户实际成交表现
        actual = self._calc_actual_paper(tr_df)

        # 4. 分评分区间表现
        score_buckets = self._by_score_bucket(sig_df)

        # 5. 分板块表现
        sector_stats = self._by_sector(sig_df)

        # 6. 盘中异动 vs 收盘选股对比
        intra_stats = self._calc_intraday_stats(intra_df)

        return {
            "days": days or "all",
            "theoretical": theo,
            "planned_sim": planned,
            "actual_paper": actual,
            "by_score_bucket": score_buckets,
            "by_sector": sector_stats,
            "intraday_stats": intra_stats,
        }

    @staticmethod
    def _effective_ret(df: pd.DataFrame) -> pd.Series:
        if df.empty:
            return pd.Series(dtype=float)
        return df["ret_5d"].combine_first(df["ret_3d"]).combine_first(df["ret_1d"])

    def _calc_signal_stats(self, df: pd.DataFrame) -> dict:
        total = len(df)
        if total == 0:
            return {"total": 0, "tracked": 0, "up_ratio": 0.0, "down_ratio": 0.0,
                    "avg_ret": 0.0, "avg_win": 0.0, "avg_loss": 0.0, "max_gain": 0.0, "max_dd": 0.0}
        rets = self._effective_ret(df).dropna()
        n = len(rets)
        if n == 0:
            return {"total": total, "tracked": 0, "up_ratio": 0.0, "down_ratio": 0.0,
                    "avg_ret": 0.0, "avg_win": 0.0, "avg_loss": 0.0, "max_gain": 0.0, "max_dd": 0.0}
        wins = rets[rets > 0]
        losses = rets[rets <= 0]
        return {
            "total": total,
            "tracked": n,
            "up_ratio": round(len(wins) / n * 100, 2),
            "down_ratio": round(len(losses) / n * 100, 2),
            "avg_ret": round(float(rets.mean()), 2),
            "avg_win": round(float(wins.mean()), 2) if not wins.empty else 0.0,
            "avg_loss": round(float(losses.mean()), 2) if not losses.empty else 0.0,
            "max_gain": round(float(df["max_gain_5d"].dropna().max()), 2) if df["max_gain_5d"].notna().any() else 0.0,
            "max_dd": round(float(df["max_dd_5d"].dropna().min()), 2) if df["max_dd_5d"].notna().any() else 0.0,
        }

    def _calc_planned_sim(self, df: pd.DataFrame) -> dict:
        if df.empty:
            return {"eligible": 0, "win_rate": 0.0, "avg_net_ret": 0.0}
        sub = df[(df["entry_valid"] == 1) & (df["track_status"].isin(["completed", "partial"]))].copy()
        if sub.empty:
            return {"eligible": 0, "win_rate": 0.0, "avg_net_ret": 0.0}
        rets = []
        for _, r in sub.iterrows():
            base = float(r["price"] or 0)
            if base <= 0:
                continue
            if r["hit_sl"] == 1 and r["stop_loss"]:
                gross = (float(r["stop_loss"]) / base - 1) * 100
            elif r["hit_tp"] == 1 and r["take_profit"]:
                gross = (float(r["take_profit"]) / base - 1) * 100
            else:
                v = r["ret_5d"] if not pd.isna(r["ret_5d"]) else (r["ret_3d"] if not pd.isna(r["ret_3d"]) else r["ret_1d"])
                if pd.isna(v):
                    continue
                gross = float(v)
            rets.append(gross - 0.25)  # 扣除双边手续费、印花税与滑点估算
        if not rets:
            return {"eligible": 0, "win_rate": 0.0, "avg_net_ret": 0.0}
        wins = [x for x in rets if x > 0]
        return {
            "eligible": len(rets),
            "win_rate": round(len(wins) / len(rets) * 100, 2),
            "avg_net_ret": round(sum(rets) / len(rets), 2),
        }

    @staticmethod
    def _calc_actual_paper(tr_df: pd.DataFrame) -> dict:
        if tr_df.empty:
            return {"trades": 0, "win_rate": 0.0, "avg_ret": 0.0, "total_pnl": 0.0}
        wins = tr_df[tr_df["pnl"] > 0]
        losses = tr_df[tr_df["pnl"] <= 0]
        return {
            "trades": len(tr_df),
            "win_rate": round(len(wins) / len(tr_df) * 100, 2),
            "avg_ret": round(float(tr_df["pnl_pct"].mean()), 2),
            "total_pnl": round(float(tr_df["pnl"].sum()), 2),
            "avg_win": round(float(wins["pnl"].mean()), 2) if not wins.empty else 0.0,
            "avg_loss": round(float(losses["pnl"].mean()), 2) if not losses.empty else 0.0,
        }

    def separate_performance_summary(self) -> dict:
        """严格分离三类统计：1.系统推荐信号 2.我的实际买入(个人实盘档案) 3.我的模拟交易(10000元模拟账户)。"""
        sig_df = self.db.query_df("SELECT * FROM signal_history")
        sys_stats = self._calc_signal_stats(sig_df)

        # 我的实际买入与平仓统计（仅 user_trade_actions）
        act_all = self.db.query_df("SELECT * FROM user_trade_actions ORDER BY id")
        act_closed = act_all[act_all["action_type"].isin(["reduce", "take_profit", "stop_loss", "sell"]) & act_all["realized_pnl"].notna()] if not act_all.empty else pd.DataFrame()
        user_stats = self._pnl_series_stats(act_closed, pnl_col="realized_pnl", total_actions=len(act_all))

        # 我的模拟交易统计（仅 trades）
        tr_df = self.db.query_df("SELECT * FROM trades WHERE status='closed' ORDER BY id")
        paper_stats = self._pnl_series_stats(tr_df, pnl_col="pnl", total_actions=len(self.db.query("SELECT id FROM trades")))
        eq_dd = self.db.query_one("SELECT COALESCE(MAX(drawdown), 0) AS m FROM equity_curve")["m"]
        paper_stats["max_drawdown_pct"] = round(float(eq_dd or 0.0), 2)

        return {
            "system_signals": sys_stats,
            "user_actual": user_stats,
            "paper_trading": paper_stats,
        }

    @staticmethod
    def _pnl_series_stats(df: pd.DataFrame, pnl_col: str, total_actions: int) -> dict:
        if df.empty:
            return {
                "total_records": total_actions, "closed_count": 0, "win_rate": 0.0,
                "total_pnl": 0.0, "avg_win": 0.0, "avg_loss": 0.0, "max_drawdown_amt": 0.0,
            }
        pnls = pd.to_numeric(df[pnl_col], errors="coerce").dropna()
        if pnls.empty:
            return {
                "total_records": total_actions, "closed_count": 0, "win_rate": 0.0,
                "total_pnl": 0.0, "avg_win": 0.0, "avg_loss": 0.0, "max_drawdown_amt": 0.0,
            }
        wins = pnls[pnls > 0]
        losses = pnls[pnls <= 0]
        cum = pnls.cumsum()
        peak = cum.cummax()
        dd_amt = float((peak - cum).max()) if not cum.empty else 0.0
        return {
            "total_records": total_actions,
            "closed_count": len(pnls),
            "win_rate": round(len(wins) / len(pnls) * 100, 2),
            "total_pnl": round(float(pnls.sum()), 2),
            "avg_win": round(float(wins.mean()), 2) if not wins.empty else 0.0,
            "avg_loss": round(float(losses.mean()), 2) if not losses.empty else 0.0,
            "max_drawdown_amt": round(dd_amt, 2),
        }

    def _by_score_bucket(self, df: pd.DataFrame) -> pd.DataFrame:
        if df.empty:
            return pd.DataFrame()
        d = df.copy()
        d["eff_ret"] = self._effective_ret(d)
        d = d.dropna(subset=["eff_ret"])
        if d.empty:
            return pd.DataFrame()
        d["bucket"] = pd.cut(d["score"], bins=[-1, 60, 70, 80, 101], labels=["<60", "60-70", "70-80", ">=80"])
        g = d.groupby("bucket", observed=False).agg(
            count=("eff_ret", "count"),
            avg_ret=("eff_ret", "mean"),
            win_rate=("eff_ret", lambda s: (s > 0).mean() * 100),
        ).reset_index()
        g["avg_ret"] = g["avg_ret"].round(2)
        g["win_rate"] = g["win_rate"].round(2)
        return g

    def _by_sector(self, df: pd.DataFrame) -> pd.DataFrame:
        if df.empty:
            return pd.DataFrame()
        d = df.copy()
        d["eff_ret"] = self._effective_ret(d)
        d = d[d["sector"].fillna("") != ""].dropna(subset=["eff_ret"])
        if d.empty:
            return pd.DataFrame()
        g = d.groupby("sector").agg(
            count=("eff_ret", "count"),
            avg_ret=("eff_ret", "mean"),
            win_rate=("eff_ret", lambda s: (s > 0).mean() * 100),
        ).reset_index().sort_values(["avg_ret", "count"], ascending=[False, False])
        g["avg_ret"] = g["avg_ret"].round(2)
        g["win_rate"] = g["win_rate"].round(2)
        return g.head(15)

    @staticmethod
    def _calc_intraday_stats(df: pd.DataFrame) -> dict:
        if df.empty:
            return {"total": 0, "tracked": 0, "avg_ret_t1": 0.0}
        rets = df["ret_t1"].dropna()
        return {
            "total": len(df),
            "tracked": len(rets),
            "avg_ret_t1": round(float(rets.mean()), 2) if not rets.empty else 0.0,
        }

    # ------------------------------------------------------------------ AI 实战评估中心（三组公平对照）
    @staticmethod
    def _net_sim_return(row: pd.Series, cost_pct: float = 0.25) -> float | None:
        base = float(row.get("price") or 0)
        if base <= 0:
            return None
        if row.get("hit_sl") == 1 and row.get("stop_loss"):
            gross = (float(row["stop_loss"]) / base - 1.0) * 100.0
        elif row.get("hit_tp") == 1 and row.get("take_profit"):
            gross = (float(row["take_profit"]) / base - 1.0) * 100.0
        else:
            r = row.get("ret_5d")
            if pd.isna(r):
                r = row.get("ret_3d")
            if pd.isna(r):
                r = row.get("ret_1d")
            if pd.isna(r):
                return None
            gross = float(r)
        return round(gross - cost_pct, 2)

    @classmethod
    def _calc_group_metrics(cls, sub: pd.DataFrame) -> dict:
        if sub.empty:
            return {
                "count": 0, "win_rate": 0.0, "avg_net_ret": 0.0, "profit_factor": 0.0,
                "max_dd": 0.0, "avg_ret_1d": 0.0, "avg_ret_3d": 0.0, "avg_ret_5d": 0.0,
                "sample_warning": "样本不足，仅供参考",
            }
        rets = sub["net_ret"].dropna()
        n = len(rets)
        if n == 0:
            return {
                "count": 0, "win_rate": 0.0, "avg_net_ret": 0.0, "profit_factor": 0.0,
                "max_dd": 0.0, "avg_ret_1d": 0.0, "avg_ret_3d": 0.0, "avg_ret_5d": 0.0,
                "sample_warning": "样本不足，仅供参考",
            }
        wins = rets[rets > 0]
        losses = rets[rets <= 0]
        sum_win = float(wins.sum()) if not wins.empty else 0.0
        sum_loss = abs(float(losses.sum())) if not losses.empty else 0.0
        pf = round(sum_win / sum_loss, 2) if sum_loss > 0 else (99.0 if sum_win > 0 else 0.0)
        max_dd = round(float(sub["max_dd_5d"].dropna().min()), 2) if sub["max_dd_5d"].notna().any() else 0.0

        def _mean_col(col: str) -> float:
            s = sub[col].dropna() if col in sub.columns else pd.Series(dtype=float)
            return round(float(s.mean()), 2) if not s.empty else 0.0

        return {
            "count": n,
            "win_rate": round(len(wins) / n * 100.0, 2),
            "avg_net_ret": round(float(rets.mean()), 2),
            "profit_factor": pf,
            "max_dd": max_dd,
            "avg_ret_1d": _mean_col("ret_1d"),
            "avg_ret_3d": _mean_col("ret_3d"),
            "avg_ret_5d": _mean_col("ret_5d"),
            "sample_warning": "样本不足，仅供参考" if n < 20 else "",
        }

    def evaluate_ai_vs_quant(self, days: int | None = None, cost_pct: float = 0.25) -> dict:
        """复用 signal_history 与 ai_signal_eval 左连接，公平对比纯量化组 / AI辅助组 / AI分歧组。"""
        cutoff = (pd.Timestamp.now() - pd.Timedelta(days=days)).strftime("%Y-%m-%d") if days else ""
        sql = (
            "SELECT s.*, "
            "e.ai_decision, e.ai_model, e.ai_alignment, e.ai_major_risk, e.ai_elapsed_ms, e.ai_cached "
            "FROM signal_history s "
            "LEFT JOIN ai_signal_eval e ON s.trade_date = e.trade_date AND s.code = e.code "
        )
        params: tuple = ()
        if cutoff:
            sql += "WHERE s.trade_date >= ? "
            params = (cutoff,)
        sql += "ORDER BY s.trade_date DESC, s.rank ASC"

        df = self.db.query_df(sql, params=params)
        if df.empty:
            empty_g = self._calc_group_metrics(pd.DataFrame())
            return {
                "days": days or "all",
                "quant_all": empty_g,
                "ai_assisted": empty_g,
                "ai_divergent": empty_g,
                "ai_recorded_count": 0,
                "ai_agreement_rate": 0.0,
                "details": pd.DataFrame(),
            }

        df["ai_status"] = df["ai_decision"].apply(lambda x: "已记录" if pd.notna(x) and str(x).strip() else "无AI历史数据")
        df["ai_decision_disp"] = df["ai_decision"].fillna("无AI历史数据")
        df["ai_model_disp"] = df["ai_model"].fillna("--")
        df["ai_alignment_disp"] = df["ai_alignment"].fillna("无AI历史数据")

        # 公平成交条件：与电脑版一致，仅统计次日可买入(entry_valid==1)且已追踪样本
        eligible = df[(df["entry_valid"] == 1) & (df["track_status"].isin(["completed", "partial"]))].copy()
        if not eligible.empty:
            eligible["net_ret"] = eligible.apply(lambda r: self._net_sim_return(r, cost_pct=cost_pct), axis=1)
            eligible = eligible.dropna(subset=["net_ret"])
        else:
            eligible["net_ret"] = pd.Series(dtype=float)

        quant_all = self._calc_group_metrics(eligible)

        has_ai = eligible[eligible["ai_status"] == "已记录"] if not eligible.empty else eligible
        ai_assisted_df = has_ai[(has_ai["ai_decision"] == "买入") & (has_ai["ai_major_risk"].fillna(0) == 0)] if not has_ai.empty else has_ai
        ai_divergent_df = has_ai[has_ai["ai_alignment"].astype(str).str.startswith("分歧")] if not has_ai.empty else has_ai

        ai_assisted = self._calc_group_metrics(ai_assisted_df)
        ai_divergent = self._calc_group_metrics(ai_divergent_df)

        agree_cnt = int(has_ai["ai_alignment"].astype(str).str.startswith("一致").sum()) if not has_ai.empty else 0
        agree_rate = round(agree_cnt / len(has_ai) * 100.0, 2) if len(has_ai) > 0 else 0.0

        df["net_ret"] = df.apply(lambda r: self._net_sim_return(r, cost_pct=cost_pct) if r.get("entry_valid") == 1 else None, axis=1)
        detail_cols = [
            "trade_date", "code", "name", "score", "price", "ai_decision_disp",
            "ai_model_disp", "ai_alignment_disp", "ret_1d", "ret_3d", "ret_5d",
            "max_gain_5d", "max_dd_5d", "net_ret", "entry_valid", "track_status",
        ]
        details = df[[c for c in detail_cols if c in df.columns]].copy()

        return {
            "days": days or "all",
            "quant_all": quant_all,
            "ai_assisted": ai_assisted,
            "ai_divergent": ai_divergent,
            "ai_recorded_count": len(has_ai),
            "ai_agreement_rate": agree_rate,
            "details": details,
        }
