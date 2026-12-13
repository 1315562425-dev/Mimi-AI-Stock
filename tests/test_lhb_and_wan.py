"""万元格式化、龙虎榜席位分析追踪及 A/B/C 三套策略对比单元测试。"""
from __future__ import annotations

import numpy as np
import pandas as pd

from backtest.engine import BacktestEngine
from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from strategies.lhb_analyzer import LHBAnalyzer
from ui.widgets import format_wan


class _LhbBtMockProvider:
    def trade_calendar(self):
        dates = pd.date_range("2025-12-01", "2026-12-13", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def lhb(self, date):
        df = pd.DataFrame([{
            "code": "000030", "name": "富奥股份", "date": "2026-12-03", "close": 4.08, "pct_chg": 9.97,
            "amount": 250960356.0, "net_buy": 35972591.45, "buy_amt": 89503899.21, "sell_amt": 53531307.76,
            "reason": "连续三个交易日内，涨幅偏离值累计达到20%的证券", "comment": "主力做T",
        }])
        return DataResult(df=df, source="mock", dataset="lhb", data_type="history")

    def lhb_stock_seats(self, code, date, flag="买入"):
        if flag == "买入":
            df = pd.DataFrame([
                {"rank": 1, "seat_name": "机构专用", "buy_amt": 30000000.0, "sell_amt": 0.0, "net_amt": 30000000.0},
                {"rank": 2, "seat_name": "机构专用", "buy_amt": 25000000.0, "sell_amt": 0.0, "net_amt": 25000000.0},
                {"rank": 3, "seat_name": "华泰证券上海分公司", "buy_amt": 20000000.0, "sell_amt": 0.0, "net_amt": 20000000.0},
            ])
        else:
            df = pd.DataFrame([
                {"rank": 1, "seat_name": "东方财富拉萨团结路", "buy_amt": 0.0, "sell_amt": 15000000.0, "net_amt": -15000000.0},
            ])
        return DataResult(df=df, source="mock", dataset="seats", data_type="history")

    def daily_hist(self, code, start, end, adjust="qfq"):
        dates = pd.date_range("2025-11-01", "2026-12-11", freq="B").strftime("%Y-%m-%d")
        n = len(dates)
        close = np.linspace(10.0, 14.0, n) + np.sin(np.arange(n) / 5.0) * 0.4
        vol = np.full(n, 20_000_000.0)
        vol[60:80] = 38_000_000.0
        df = pd.DataFrame({
            "date": dates, "open": close - 0.05, "high": close + 0.15,
            "low": close - 0.15, "close": close, "volume": vol,
            "amount": close * vol, "turnover": 5.0, "pct_chg": 1.2,
        })
        return DataResult(df=df, source="mock", dataset="hist", data_type="history")


def test_wan_formatting():
    assert format_wan(10000) == "1.00 万元"
    assert format_wan(50000) == "5.00 万元"
    assert format_wan(1250000) == "125.00 万元"
    assert format_wan(-5000) == "-0.50 万元"
    assert format_wan(None) == "--"


def test_lhb_analyzer_and_abc_comparison():
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_LhbBtMockProvider())
    lhb = LHBAnalyzer(repo, db)

    res = lhb.fetch_and_save("2026-12-03")
    assert res["ok"] and len(res["df"]) == 1

    seat_res = lhb.analyze_stock_seats("000030", "2026-12-03", "富奥股份")
    assert seat_res["ok"] and seat_res["conclusion"] == "偏积极"
    assert seat_res["inst_net"] > 0

    tr = lhb.track_history()
    assert tr["updated"] == 1
    qdf = lhb.query_history(code="000030")
    assert qdf.iloc[0]["track_status"] == "completed"

    # A/B/C 三套策略公平对比（近一年）
    bt = BacktestEngine(repo, db)
    comp = bt.compare_strategies(["000030"], names={"000030": "富奥股份"}, initial_capital=10000.0)
    assert len(comp["table"]) == 3
    assert set(comp["results"].keys()) == {"A", "B", "C"}
    assert "表现最佳" in comp["summary"]
    db.close()
