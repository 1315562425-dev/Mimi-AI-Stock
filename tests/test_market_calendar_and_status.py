"""交易日历与市场监控状态管理测试：周末、节假日、盘前、集合竞价、盘中、午间休市、收盘后及模拟测试模式隔离。"""
from __future__ import annotations

from datetime import datetime

import pandas as pd

from core.market_rules import market_status
from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from strategies.intraday_monitor import IntradayMonitor, intraday_phase
from trading.engine import PaperTradingEngine


class _CalStatusMockProvider:
    def trade_calendar(self):
        # 排除 2026-10-01 (周四，国庆法定节假日) 作为节假日测试样本
        dates = [
            d.strftime("%Y-%m-%d")
            for d in pd.date_range("2026-09-25", "2026-10-15", freq="B")
            if d.strftime("%Y-%m-%d") != "2026-10-01"
        ]
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def spot(self, is_trading_day=True):
        df = pd.DataFrame([
            {"code": "600001", "name": "样本A", "price": 10.60, "pct_chg": 6.0, "amount": 2e8,
             "high": 10.65, "low": 9.95, "open": 10.0, "prev_close": 10.0, "turnover": 5.0, "volume_ratio": 2.5},
        ])
        return DataResult(
            df=df, source="mock", dataset="spot",
            data_type="realtime" if is_trading_day else "delayed",
            status_label="实时" if is_trading_day else "延迟",
        )


def test_market_status_all_phases():
    # 周末（2026-12-13 周日）
    code, lbl, mon, trd = market_status(datetime(2026, 12, 13, 10, 0), is_trading_day=False)
    assert code == "closed_weekend" and "休市中" in lbl and not mon and not trd

    # 法定节假日（工作日但非交易日）
    code, lbl, mon, trd = market_status(datetime(2026, 10, 1, 10, 0), is_trading_day=False)
    assert code == "closed_holiday" and "休市中" in lbl and not mon and not trd

    # 交易日盘前
    code, lbl, mon, trd = market_status(datetime(2026, 10, 9, 9, 5), is_trading_day=True)
    assert code == "pre_open" and "非交易时段" in lbl and not mon and not trd

    # 集合竞价
    code, lbl, mon, trd = market_status(datetime(2026, 10, 9, 9, 20), is_trading_day=True)
    assert code == "auction" and "集合竞价" in lbl and mon and not trd

    # 交易日盘中连续竞价
    code, lbl, mon, trd = market_status(datetime(2026, 10, 9, 10, 15), is_trading_day=True)
    assert code == "trading" and lbl == "盘中监控中" and mon and trd
    pcode, plbl = intraday_phase(datetime(2026, 10, 9, 10, 15), is_trading_day=True)
    assert pcode == "morning" and "盘中监控中" in plbl

    # 午间休市
    code, lbl, mon, trd = market_status(datetime(2026, 10, 9, 12, 0), is_trading_day=True)
    assert code == "lunch" and lbl == "午间休市" and not mon and not trd

    # 收盘后
    code, lbl, mon, trd = market_status(datetime(2026, 10, 9, 15, 30), is_trading_day=True)
    assert code == "after_close" and lbl == "已收盘" and not mon and not trd


def test_closed_market_blocks_real_alerts_and_sim_test_isolation():
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_CalStatusMockProvider())
    mon = IntradayMonitor(repo, db)
    trading = PaperTradingEngine(repo, db)

    # 1. 节假日(2026-10-01) 与 周末(2026-10-03) 禁止触发真实盘中异动
    for dt in (datetime(2026, 10, 1, 10, 0), datetime(2026, 10, 3, 10, 0),
               datetime(2026, 10, 9, 12, 0), datetime(2026, 10, 9, 15, 30)):
        res = mon.scan(now=dt, sim_test=False)
        assert not res["ok"] and res["blocked"]
        assert len(db.query("SELECT * FROM intraday_alerts")) == 0

    # 2. 休市期间开启「模拟测试模式」：可产出测试结果，但严禁写入 intraday_alerts 或影响账户
    sim_res = mon.scan(now=datetime(2026, 10, 1, 10, 0), sim_test=True)
    assert sim_res["ok"] and sim_res["sim_test"]
    assert not sim_res["alerts"].empty
    assert (sim_res["alerts"]["data_status"] == "模拟测试(不入库)").all()
    assert len(db.query("SELECT * FROM intraday_alerts")) == 0

    # 3. 休市/非交易时段禁止自动模拟买卖
    msgs = trading.run_auto_cycle(ignore_session=False)
    assert any("非A股交易时段" in m for m in msgs)
    assert len(db.query("SELECT * FROM orders")) == 0
    db.close()
