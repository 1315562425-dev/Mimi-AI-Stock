"""基础模块单元测试：配置、交易规则、数据库、技术指标、数据仓库。"""
from __future__ import annotations

from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd

from config.settings import Settings
from core.market_rules import (
    board_of,
    floor_lot,
    in_trading_session,
    is_limit_down,
    is_limit_up,
    is_st,
    limit_down_price,
    limit_pct,
    limit_up_price,
)
from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from strategies.indicators import add_indicators


def test_settings_save_load(tmp_path: Path):
    cfg = tmp_path / "settings.json"
    s = Settings(cfg)
    assert s.get("account", "initial_capital") == 10000.0
    s.set("account", "max_positions", 4)
    s.save()
    s2 = Settings(cfg)
    assert s2.get("account", "max_positions") == 4


def test_market_rules():
    assert board_of("600519") == "main"
    assert board_of("300750") == "chinext"
    assert board_of("688981") == "star"
    assert board_of("830799") == "bj"
    assert limit_pct("600519", "贵州茅台") == 0.10
    assert limit_pct("600000", "ST某某") == 0.05
    assert limit_pct("300750", "宁德时代") == 0.20
    assert is_st("*ST新潮")
    assert limit_up_price(10.00, "600000") == 11.00
    assert limit_down_price(10.00, "600000") == 9.00
    assert is_limit_up(11.00, 10.00, "600000")
    assert is_limit_down(9.00, 10.00, "600000")
    assert floor_lot(299) == 200
    assert floor_lot(99) == 0
    assert in_trading_session(datetime(2026, 12, 11, 10, 0))
    assert not in_trading_session(datetime(2026, 12, 11, 12, 0))
    assert not in_trading_session(datetime(2026, 12, 11, 15, 5))


def test_database_tx_and_kv():
    db = Database(":memory:")
    db.set_kv("k1", "v1")
    assert db.get_kv("k1") == "v1"
    try:
        with db.transaction() as c:
            c.execute("INSERT INTO kv(key,value,updated_at) VALUES('k2','v2','now')")
            raise RuntimeError("rollback")
    except RuntimeError:
        pass
    assert db.get_kv("k2") is None
    db.close()


def test_indicators_no_future_leak():
    n = 80
    dates = pd.date_range("2026-01-01", periods=n, freq="B").strftime("%Y-%m-%d")
    close = np.linspace(10.0, 20.0, n) + np.sin(np.arange(n)) * 0.3
    df = pd.DataFrame({
        "date": dates,
        "open": close - 0.1,
        "high": close + 0.3,
        "low": close - 0.3,
        "close": close,
        "volume": np.full(n, 1_000_000.0),
    })
    full = add_indicators(df)
    part = add_indicators(df.iloc[:60].copy())
    # 截断后第60行（index 59）的指标必须与全量第60行一致，证明无未来函数
    for col in ("ma5", "ma20", "rsi14", "atr14", "macd", "high20_prev"):
        assert np.isclose(full[col].iloc[59], part[col].iloc[59], equal_nan=True), f"mismatch {col}"


class _MockProvider:
    def trade_calendar(self):
        dates = pd.date_range("2025-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def daily_hist(self, code, start, end, adjust="qfq"):
        dates = pd.date_range("2026-06-01", "2026-12-11", freq="B").strftime("%Y-%m-%d")
        df = pd.DataFrame({
            "date": dates,
            "open": 10.0, "high": 10.5, "low": 9.8, "close": 10.2,
            "volume": 1e6, "amount": 1e7, "turnover": 2.0, "pct_chg": 1.0,
        })
        return DataResult(df=df, source="mock", dataset="hist", data_type="history")


def test_repository_cache():
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_MockProvider())
    assert repo.is_trading_day("2026-12-11")
    df = repo.get_hist("000001", days=30, end="2026-12-11")
    assert len(df) == 30
    assert df["date"].iloc[-1] == "2026-12-11"
    # 第二次应命中缓存
    df2 = repo.get_hist("000001", days=30, end="2026-12-11")
    assert len(df2) == 30
    db.close()
