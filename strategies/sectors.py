"""热点板块与资金流分析（V1.1）。"""
from __future__ import annotations

import pandas as pd

from core.logger import get_logger
from data.repository import MarketRepository
from database.db import Database, now_str

log = get_logger("strategies.sectors")


class SectorAnalyzer:
    def __init__(self, repo: MarketRepository, db: Database):
        self.repo = repo
        self.db = db

    def analyze(self, trade_date: str | None = None) -> dict:
        """获取并评分行业/概念板块、资金流向、龙虎榜。失败时保留空表并给出错误信息。"""
        trade_date = trade_date or self.repo.last_completed_trading_day()
        ind_df, ind_err = self._score_kind("industry", trade_date)
        con_df, con_err = self._score_kind("concept", trade_date)

        lhb_res = self.repo.lhb(trade_date)
        lhb_df = lhb_res.df if lhb_res.ok else pd.DataFrame()

        return {
            "trade_date": trade_date,
            "industry": ind_df,
            "concept": con_df,
            "lhb": lhb_df,
            "errors": [e for e in (ind_err, con_err, "" if lhb_res.ok else f"龙虎榜:{lhb_res.error}") if e],
        }

    def _score_kind(self, kind: str, trade_date: str) -> tuple[pd.DataFrame, str]:
        sec_res = self.repo.sector_list(kind)
        flow_res = self.repo.sector_fund_flow(kind)
        if not sec_res.ok and not flow_res.ok:
            return pd.DataFrame(), f"{kind}:{sec_res.error or flow_res.error}"

        if sec_res.ok:
            df = sec_res.df.copy()
        else:
            df = flow_res.df.rename(columns={"top_stock": "leader"}).copy()
            for c in ("up_count", "down_count"):
                df[c] = float("nan")

        if flow_res.ok and not flow_res.empty:
            fcols = [c for c in ("name", "net_inflow", "net_inflow_pct") if c in flow_res.df.columns]
            df = df.merge(flow_res.df[fcols].drop_duplicates("name"), on="name", how="left")
        elif "net_inflow_ths" in df.columns:
            df["net_inflow"] = df["net_inflow_ths"]
        else:
            df["net_inflow"] = float("nan")

        # 板块强度评分：涨幅(50%) + 资金净流入分位(30%) + 涨跌家数比(20%)
        pct = pd.to_numeric(df.get("pct_chg"), errors="coerce").fillna(0.0)
        pct_score = pct.rank(pct=True) * 50.0

        inflow = pd.to_numeric(df.get("net_inflow"), errors="coerce")
        if inflow.notna().any():
            flow_score = inflow.fillna(0.0).rank(pct=True) * 30.0
        else:
            flow_score = pd.Series(15.0, index=df.index)

        up = pd.to_numeric(df.get("up_count"), errors="coerce")
        down = pd.to_numeric(df.get("down_count"), errors="coerce")
        total = (up + down).replace(0, float("nan"))
        breadth = (up / total).fillna(0.5) * 20.0

        df["strength"] = (pct_score + flow_score + breadth).round(2)
        df = df.sort_values("strength", ascending=False).reset_index(drop=True)
        df["rank"] = df.index + 1

        ts = now_str()
        with self.db.transaction() as c:
            c.execute("DELETE FROM sector_rank WHERE trade_date=? AND kind=?", (trade_date, kind))
            c.executemany(
                "INSERT INTO sector_rank(trade_date,kind,name,pct_chg,net_inflow,up_count,down_count,leader,strength,rank,created_at) "
                "VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                [(
                    trade_date, kind, str(r.get("name", "")),
                    _f(r.get("pct_chg")), _f(r.get("net_inflow")),
                    _i(r.get("up_count")), _i(r.get("down_count")),
                    str(r.get("leader", "") or ""), _f(r.get("strength")), int(r["rank"]), ts,
                ) for _, r in df.iterrows()],
            )
        return df, ""

    def load_cached(self, trade_date: str | None = None, kind: str = "industry") -> pd.DataFrame:
        if trade_date:
            return self.db.query_df(
                "SELECT * FROM sector_rank WHERE trade_date=? AND kind=? ORDER BY rank", (trade_date, kind))
        row = self.db.query_one("SELECT MAX(trade_date) AS d FROM sector_rank WHERE kind=?", (kind,))
        if not row or not row["d"]:
            return pd.DataFrame()
        return self.db.query_df("SELECT * FROM sector_rank WHERE trade_date=? AND kind=? ORDER BY rank", (row["d"], kind))

    @staticmethod
    def hot_sector_set(ind_df: pd.DataFrame, top_n: int = 10) -> dict[str, int]:
        """返回前 top_n 热点行业 -> 排名。"""
        if ind_df is None or ind_df.empty:
            return {}
        top = ind_df.head(top_n)
        return {str(r["name"]): int(r["rank"]) for _, r in top.iterrows()}


def _f(v):
    try:
        return None if pd.isna(v) else float(v)
    except (TypeError, ValueError):
        return None


def _i(v):
    try:
        return None if pd.isna(v) else int(v)
    except (TypeError, ValueError):
        return None
