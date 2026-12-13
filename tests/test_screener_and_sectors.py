"""选股器与热点板块单元测试。"""
from __future__ import annotations

import numpy as np
import pandas as pd

from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from strategies.screener import StrongStockScreener, build_trade_plan, score_latest_bar
from strategies.sectors import SectorAnalyzer


class _FakeProvider:
    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def spot(self, is_trading_day=True):
        df = pd.DataFrame([
            {"code": "600001", "name": "强势样本A", "price": 15.0, "pct_chg": 5.2, "change": 0.74,
             "volume": 5_000_000, "amount": 3.5e8, "amplitude": 6.0, "high": 15.2, "low": 14.3,
             "open": 14.4, "prev_close": 14.26, "volume_ratio": 1.8, "turnover": 6.5},
            {"code": "600002", "name": "*ST退市风险", "price": 5.0, "pct_chg": 4.9, "change": 0.23,
             "volume": 2_000_000, "amount": 2.0e8, "amplitude": 5.0, "high": 5.0, "low": 4.8,
             "open": 4.8, "prev_close": 4.77, "volume_ratio": 1.5, "turnover": 4.0},
            {"code": "830001", "name": "北交所样本", "price": 12.0, "pct_chg": 6.0, "change": 0.68,
             "volume": 2_000_000, "amount": 2.0e8, "amplitude": 6.0, "high": 12.1, "low": 11.4,
             "open": 11.4, "prev_close": 11.32, "volume_ratio": 1.5, "turnover": 5.0},
        ])
        return DataResult(df=df, source="mock", dataset="spot", data_type="delayed")

    def daily_hist(self, code, start, end, adjust="qfq"):
        n = 70
        dates = pd.date_range("2026-09-01", periods=n, freq="B").strftime("%Y-%m-%d")
        close = np.linspace(11.0, 15.0, n)
        vol = np.full(n, 2_000_000.0)
        vol[-1] = 3_600_000.0  # 放量突破
        df = pd.DataFrame({
            "date": dates, "open": close - 0.15, "high": close + 0.2,
            "low": close - 0.2, "close": close, "volume": vol,
            "amount": close * vol, "turnover": 6.5, "pct_chg": 1.5,
        })
        return DataResult(df=df, source="mock", dataset="hist", data_type="history")

    def sector_list(self, kind="industry", is_trading_day=True):
        df = pd.DataFrame([
            {"name": "半导体", "pct_chg": 4.2, "up_count": 40, "down_count": 5, "leader": "样本A", "leader_pct": 10.0},
            {"name": "煤炭", "pct_chg": -1.1, "up_count": 5, "down_count": 30, "leader": "样本B", "leader_pct": 1.2},
        ])
        return DataResult(df=df, source="mock", dataset=f"sector_{kind}", data_type="delayed")

    def sector_fund_flow(self, kind="industry", is_trading_day=True):
        df = pd.DataFrame([
            {"name": "半导体", "pct_chg": 4.2, "net_inflow": 2.5e9, "net_inflow_pct": 5.0, "top_stock": "样本A"},
            {"name": "煤炭", "pct_chg": -1.1, "net_inflow": -5e8, "net_inflow_pct": -2.0, "top_stock": "样本B"},
        ])
        return DataResult(df=df, source="mock", dataset=f"flow_{kind}", data_type="delayed")

    def lhb(self, date):
        df = pd.DataFrame([{"code": "600001", "name": "强势样本A", "net_buy": 5e7}])
        return DataResult(df=df, source="mock", dataset="lhb", data_type="history")


def test_sector_and_screener():
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_FakeProvider())
    sa = SectorAnalyzer(repo, db)
    sec_out = sa.analyze("2026-12-11")
    assert sec_out["industry"].iloc[0]["name"] == "半导体"
    hot = sa.hot_sector_set(sec_out["industry"], top_n=5)
    assert hot["半导体"] == 1

    screener = StrongStockScreener(repo, db)
    res = screener.scan(hot_sectors=hot, industry_map={"600001": "半导体"}, lhb_map={"600001": 5e7})
    assert res.error == ""
    assert len(res.candidates) == 1  # *ST 和北交所已被过滤
    row = res.candidates.iloc[0]
    assert row["code"] == "600001"
    assert row["score"] >= 60
    assert row["signal"] == 1
    assert row["stop_loss"] < row["close"] < row["take_profit"]

    cached = screener.load_cached()
    assert len(cached) == 1
    db.close()


def test_score_and_plan_bounds():
    s = pd.Series({
        "close": 20.0, "ma5": 19.5, "ma10": 19.0, "ma20": 18.2, "ma60": 16.5,
        "ma20_slope": 0.03, "vol_ratio5": 1.8, "turnover": 6.0,
        "dif": 0.5, "dea": 0.3, "macd": 0.4, "rsi14": 62.0,
        "high20_prev": 19.8, "ret5": 0.08, "close_pos": 0.85, "pct": 4.0, "atr14": 0.6,
    })
    sc, sig, reasons = score_latest_bar(s, sector_rank=2, lhb_net_buy=1e7)
    assert sc >= 80 and sig
    plan = build_trade_plan(s)
    assert plan["entry_low"] <= plan["ref_close"] <= plan["entry_high"]
    assert plan["stop_loss"] < plan["ref_close"] < plan["take_profit"]
