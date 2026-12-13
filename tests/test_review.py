"""每日复盘模块单元测试。"""
from __future__ import annotations

import pandas as pd

from ai.engine import AIAnalyzer
from ai.llm_client import LLMClient
from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from reports.daily_review import DailyReviewGenerator
from trading.engine import PaperTradingEngine


class _RevMockProvider:
    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def index_spot(self, is_trading_day=True):
        df = pd.DataFrame([
            {"code": "000001", "name": "上证指数", "price": 3629.1, "pct_chg": 0.65, "change": 23.0, "amount": 5e11},
            {"code": "399006", "name": "创业板指", "price": 2316.9, "pct_chg": 1.10, "change": 25.0, "amount": 3e11},
        ])
        return DataResult(df=df, source="mock", dataset="idx", data_type="delayed")

    def market_activity(self):
        df = pd.DataFrame([{"up": 3100, "down": 1800, "limit_up": 65, "limit_down": 6}])
        return DataResult(df=df, source="mock", dataset="act", data_type="snapshot")


def test_daily_review_12_sections():
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_RevMockProvider())
    trading = PaperTradingEngine(repo, db)
    ai = AIAnalyzer(db, client=LLMClient({"provider": "rule"}))
    gen = DailyReviewGenerator(repo, db, trading, ai)

    res = gen.generate("2026-12-11")
    md = res["content"]
    for title in (
        "1. 今日大盘环境", "2. 今日热点板块", "3. 今日强势股排名",
        "4. 今日买入和卖出记录", "5. 当前持仓", "6~10. 账户绩效统计",
        "11. AI 交易总结", "12. 下一交易日观察名单",
    ):
        assert title in md
    assert len(db.query("SELECT * FROM reports WHERE trade_date='2026-12-11'")) == 1
    db.close()
