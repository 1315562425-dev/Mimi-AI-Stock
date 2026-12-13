"""风控与回测引擎单元测试。"""
from __future__ import annotations

import numpy as np
import pandas as pd

from backtest.engine import BacktestEngine
from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from risk.manager import RiskManager


def test_risk_manager_sizing_and_costs():
    rm = RiskManager()
    # 10000元总资产，2%单笔风险=200元，买价10元，止损9.5元(每股风险0.5元)-> 400股(4000元 <= 4500元上限)
    qty = rm.calc_position_size(10000.0, 10000.0, 10.0, 9.5)
    assert qty == 400
    assert qty % 100 == 0

    # 买入手续费最低5元
    assert rm.calc_buy_fee(4000.0) >= 5.0
    # 卖出含印花税(0.05%)
    fee, tax = rm.calc_sell_costs(10000.0)
    assert fee >= 5.0
    assert tax == 5.0

    # 禁止重复买入同一只股票
    ok, msg = rm.can_open_position("600001", {"600001": {}}, set(), 10000.0, 0.0, 0.0)
    assert not ok and "重复" in msg


class _BtProvider:
    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def daily_hist(self, code, start, end, adjust="qfq"):
        n = 90
        dates = pd.date_range("2026-06-01", periods=n, freq="B").strftime("%Y-%m-%d")
        # 前30天盘整，随后放量上涨触发信号并止盈
        close = np.concatenate([
            np.full(35, 10.0),
            np.linspace(10.2, 13.5, 55),
        ])
        vol = np.full(n, 20_000_000.0)
        vol[35:45] = 44_000_000.0
        df = pd.DataFrame({
            "date": dates, "open": close - 0.05, "high": close + 0.15,
            "low": close - 0.15, "close": close, "volume": vol,
            "amount": close * vol, "turnover": 6.0, "pct_chg": 1.0,
        })
        return DataResult(df=df, source="mock", dataset="hist", data_type="history")


def test_backtest_t1_and_persistence():
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_BtProvider())
    bt = BacktestEngine(repo, db)
    res = bt.run(["600001"], names={"600001": "回测样本"}, initial_capital=10000.0)
    assert res.run_id >= 1
    assert not res.equity_df.empty
    assert res.metrics["trade_count"] >= 1
    assert res.metrics["actual_start"] and res.metrics["actual_end"]
    assert res.metrics["completeness_pct"] == 100.0
    # 严格验证 T+1：所有交易的卖出日期必须严格晚于买入日期
    for _, tr in res.trades_df.iterrows():
        assert tr["sell_date"] > tr["buy_date"]
        assert tr["qty"] % 100 == 0
        assert tr["fees"] > 0
    # 验证已持久化到数据库
    assert len(db.query("SELECT * FROM backtest_runs")) == 1
    assert len(db.query("SELECT * FROM backtest_trades")) == res.metrics["trade_count"]
    db.close()
