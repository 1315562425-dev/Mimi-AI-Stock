"""AI 分析引擎单元测试。"""
from __future__ import annotations

import numpy as np
import pandas as pd

from ai.engine import AIAnalyzer
from ai.llm_client import LLMClient
from database.db import Database


def test_ai_analyzer_rule_mode():
    db = Database(":memory:")
    ai = AIAnalyzer(db, client=LLMClient({"provider": "rule"}))

    idx = pd.DataFrame([
        {"code": "000001", "name": "上证指数", "pct_chg": 0.8},
        {"code": "399006", "name": "创业板指", "pct_chg": 1.2},
    ])
    sec = pd.DataFrame([{"name": "半导体"}, {"name": "软件开发"}])
    mkt = ai.analyze_market(idx, {"up": 3200, "down": 1500, "limit_up": 70, "limit_down": 5}, sec)
    assert mkt["regime"] == "偏强"
    assert mkt["provider"] == "rule"

    n = 60
    dates = pd.date_range("2026-09-01", periods=n, freq="B").strftime("%Y-%m-%d")
    close = np.linspace(12.0, 16.0, n)
    vol = np.full(n, 1_000_000.0)
    vol[-1] = 2_000_000.0
    hist = pd.DataFrame({
        "date": dates, "open": close - 0.1, "high": close + 0.2,
        "low": close - 0.2, "close": close, "volume": vol, "turnover": 5.0,
    })

    res = ai.analyze_stock("600001", "测试股", hist, sector="半导体", sector_rank=1, market_regime=mkt["regime"])
    assert res["decision"] in ("买入", "观望", "回避")
    assert res["plan"]["stop_loss"] < res["plan"]["ref_close"] < res["plan"]["take_profit"]
    assert "[结论:" in res["ai_text"]

    # 验证记录已持久化
    saved = db.query("SELECT * FROM ai_analysis WHERE code='600001'")
    assert len(saved) == 1

    # 数据不足时应给出回避与不交易理由
    short_res = ai.analyze_stock("600002", "新股", hist.iloc[:10].copy())
    assert short_res["decision"] == "回避"

    rev_txt, prov = ai.review_trades("2026-12-11", {"total": 10200, "cum_return": 2.0, "max_drawdown": 1.0}, [
        {"code": "600001", "name": "测试股", "buy_price": 15.0, "sell_price": 15.8, "pnl": 75.0, "sell_reason": "止盈"}
    ])
    assert prov == "rule" and "盈利 1 笔" in rev_txt
    db.close()
