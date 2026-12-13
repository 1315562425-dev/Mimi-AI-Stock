"""盘中监控引擎单元测试。"""
from __future__ import annotations

from datetime import datetime

import pandas as pd

from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from strategies.intraday_monitor import IntradayMonitor, intraday_phase


class _IntraMockProvider:
    def __init__(self):
        self.step = 0

    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def spot(self, is_trading_day=True):
        self.step += 1
        pct_a = 3.0 if self.step == 1 else 5.2
        amt_a = 1.0e8 if self.step == 1 else 1.5e8
        df = pd.DataFrame([
            {"code": "600001", "name": "异动股A", "price": 10.52, "pct_chg": pct_a, "amount": amt_a,
             "high": 10.55, "low": 9.95, "open": 10.0, "prev_close": 10.0, "turnover": 6.0, "volume_ratio": 2.6},
            {"code": "600002", "name": "冲高回落B", "price": 10.10, "pct_chg": 1.0, "amount": 1.2e8,
             "high": 10.85, "low": 9.90, "open": 10.2, "prev_close": 10.0, "turnover": 8.0, "volume_ratio": 1.8},
        ])
        return DataResult(df=df, source="mock", dataset="spot", data_type="realtime", status_label="实时")


def test_intraday_phases_and_alerts():
    assert intraday_phase(datetime(2026, 12, 11, 9, 20))[0] == "auction"
    assert intraday_phase(datetime(2026, 12, 11, 9, 45))[0] == "open_scan"
    assert intraday_phase(datetime(2026, 12, 11, 14, 45))[0] == "tail"

    db = Database(":memory:")
    repo = MarketRepository(db, provider=_IntraMockProvider())
    mon = IntradayMonitor(repo, db)

    # 集合竞价阶段只标 auction
    auc = mon.scan(now=datetime(2026, 12, 11, 9, 20))
    assert auc["ok"] and auc["phase"] == "auction"

    # 连续竞价两次扫描：第二次触发加速拉升与成交额激增
    repo.clear_cache()
    mon.scan(industry_map={"600001": "半导体"}, sector_pct_map={"半导体": 2.5}, now=datetime(2026, 12, 11, 9, 40))
    repo.clear_cache()
    res = mon.scan(industry_map={"600001": "半导体"}, sector_pct_map={"半导体": 2.5}, now=datetime(2026, 12, 11, 9, 42))
    assert res["ok"] and not res["alerts"].empty
    assert (res["alerts"]["code"] == "600001").any()
    assert not mon.recent_alerts().empty
    db.close()
