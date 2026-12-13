"""历史信号追踪单元测试。"""
from __future__ import annotations

import numpy as np
import pandas as pd

from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from strategies.signal_tracker import SignalTracker


class _TrackMockProvider:
    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def daily_hist(self, code, start, end, adjust="qfq"):
        if code == "600999":
            return DataResult(df=pd.DataFrame(), source="mock", dataset="hist", data_type="history", ok=False, error="缺失")
        dates = pd.date_range("2026-12-01", "2026-12-11", freq="B").strftime("%Y-%m-%d")
        close = np.linspace(10.0, 11.5, len(dates))
        df = pd.DataFrame({
            "date": dates, "open": close - 0.05, "high": close + 0.1,
            "low": close - 0.1, "close": close, "volume": 1e6, "amount": 1e7, "turnover": 3.0, "pct_chg": 1.5,
        })
        return DataResult(df=df, source="mock", dataset="hist", data_type="history")


def test_signal_save_and_track():
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_TrackMockProvider())
    tracker = SignalTracker(repo, db)

    cands = pd.DataFrame([
        {
            "trade_date": "2026-12-03", "code": "600001", "name": "追踪样本A", "sector": "半导体",
            "rank": 1, "score": 82.0, "sub_scores": {"trend": 20}, "close": 10.3, "amount": 3e8, "pct_chg": 3.0,
            "entry_low": 10.2, "entry_high": 10.6, "stop_loss": 9.8, "take_profit": 11.2, "reasons": "放量突破",
        },
        {
            "trade_date": "2026-12-03", "code": "600999", "name": "缺失样本B", "sector": "其他",
            "rank": 2, "score": 70.0, "sub_scores": {}, "close": 10.0, "amount": 2e8, "pct_chg": 2.0,
            "entry_low": 9.9, "entry_high": 10.2, "stop_loss": 9.5, "take_profit": 11.0, "reasons": "测试缺失",
        },
    ])
    n = tracker.save_daily_signals(cands)
    assert n == 2

    res = tracker.track_pending_signals()
    assert res["updated"] == 1
    assert res["missing"] == 1

    df = tracker.query_history()
    row_a = df[df["code"] == "600001"].iloc[0]
    assert row_a["track_status"] == "completed"
    assert row_a["ret_5d"] > 0
    assert row_a["hit_tp"] == 1
    assert row_a["entry_valid"] == 1

    row_b = df[df["code"] == "600999"].iloc[0]
    assert row_b["track_status"] == "missing"
    assert pd.isna(row_b["ret_1d"])
    db.close()
