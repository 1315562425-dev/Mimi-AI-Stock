"""自动模拟交易引擎单元测试：资金账本、T+1、防重复买入、涨跌停、重启恢复。"""
from __future__ import annotations

from pathlib import Path

import pandas as pd

from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from trading.engine import PaperTradingEngine


class _TradeMockProvider:
    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")


def test_paper_trading_t1_and_restart(tmp_path: Path):
    db_path = tmp_path / "sim.db"
    db1 = Database(db_path)
    repo1 = MarketRepository(db1, provider=_TradeMockProvider())
    eng1 = PaperTradingEngine(repo1, db1)

    acc0 = eng1.account_summary()
    assert acc0["initial_capital"] == 10000.0
    assert acc0["cash"] == 10000.0

    # 涨停无法买入
    ok_lu, msg_lu = eng1.submit_buy(
        "600001", "测试股A", ref_price=11.00, stop_loss=10.30, take_profit=12.40,
        trade_date="2026-12-10", execute_now_price=11.00, prev_close=10.00,
    )
    assert not ok_lu and "涨停" in msg_lu

    # 正常买入成交
    ok, msg = eng1.submit_buy(
        "600001", "测试股A", ref_price=10.00, stop_loss=9.50, take_profit=11.00,
        reason="突破信号", trade_date="2026-12-10", execute_now_price=10.00, prev_close=9.80,
    )
    assert ok, msg

    # 禁止重复买入同一只股票
    ok_dup, msg_dup = eng1.submit_buy(
        "600001", "测试股A", ref_price=10.10, stop_loss=9.50, take_profit=11.00,
        trade_date="2026-12-10", execute_now_price=10.10, prev_close=9.80,
    )
    assert not ok_dup and "已持有" in msg_dup

    # T+1：当天买入不可当天卖出
    ok_sell_same, msg_sell_same = eng1.submit_sell("600001", 10.50, trade_date="2026-12-10")
    assert not ok_sell_same and "T+1" in msg_sell_same

    db1.close()

    # 模拟重启软件：重新打开数据库并恢复账户与持仓
    db2 = Database(db_path)
    repo2 = MarketRepository(db2, provider=_TradeMockProvider())
    eng2 = PaperTradingEngine(repo2, db2)
    acc_restored = eng2.account_summary()
    assert acc_restored["position_count"] == 1
    assert acc_restored["cash"] < 10000.0

    # 次日盯市：达到止盈目标 11.00 自动卖出
    quotes = pd.DataFrame([{"code": "600001", "price": 11.10, "prev_close": 10.00}])
    events = eng2.mark_to_market(quotes, trade_date="2026-12-11")
    assert any("卖出成交" in e for e in events)

    acc_after = eng2.account_summary()
    assert acc_after["position_count"] == 0
    assert acc_after["realized_pnl"] > 0
    assert acc_after["trade_count"] == 1
    assert acc_after["win_rate"] == 100.0
    assert len(db2.query("SELECT * FROM cash_ledger")) >= 3
    db2.close()
