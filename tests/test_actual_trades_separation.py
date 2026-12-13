"""历史信号追踪与实际交易记录分离单元测试。"""
from __future__ import annotations

import pandas as pd

from ai.engine import AIAnalyzer
from ai.llm_client import LLMClient
from backtest.evaluator import StrategyEvaluator
from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from strategies.position_advisor import PositionAdvisor


class _SepMockProvider:
    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def stock_list(self):
        df = pd.DataFrame([{"code": "002708", "name": "光洋股份"}, {"code": "600001", "name": "推荐未买股"}])
        return DataResult(df=df, source="mock", dataset="list", data_type="snapshot")

    def daily_hist(self, code, start, end, adjust="qfq"):
        return DataResult(df=pd.DataFrame(), source="mock", dataset="hist", data_type="history", ok=False, error="skip")


def test_three_way_separation_and_holding_actions():
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_SepMockProvider())
    ai = AIAnalyzer(db, client=LLMClient({"provider": "rule"}))
    adv = PositionAdvisor(repo, db, ai)
    ev = StrategyEvaluator(db)

    # 1. 插入 1 条系统推荐但用户未实际买入的信号（收益 +15%）
    db.execute(
        "INSERT INTO signal_history(trade_date,code,name,sector,rank,score,price,ret_5d,track_status) "
        "VALUES('2026-12-01','600001','推荐未买股','半导体',1,88.0,10.0,15.0,'completed')"
    )

    # 验证：未实际买入的推荐股绝对不能计入用户实际盈亏或模拟交易盈亏
    sep0 = ev.separate_performance_summary()
    assert sep0["system_signals"]["total"] == 1
    assert sep0["system_signals"]["avg_ret"] == 15.0
    assert sep0["user_actual"]["total_records"] == 0
    assert sep0["user_actual"]["total_pnl"] == 0.0
    assert sep0["paper_trading"]["total_records"] == 0

    # 2. 用户手动录入实际买入建仓：光洋股份 20.00元 1000股
    ok, _, hid = adv.add_holding("002708", 20.00, 1000, buy_date="2026-12-10")
    assert ok and hid is not None

    # 加仓 500股 @ 21.50元 -> 加权成本 = (20000 + 10750)/1500 = 20.50
    ok_add, _ = adv.record_holding_action(hid, "add", 21.50, 500, trade_date="2026-12-11")
    assert ok_add
    h = db.query_one("SELECT * FROM user_holdings WHERE id=?", (hid,))
    assert h["qty"] == 1500 and abs(h["cost_price"] - 20.50) < 0.01

    # 止盈减仓 1000股 @ 22.50元 -> 实现盈利 (22.50 - 20.50) * 1000 = +2000.00
    ok_tp, _ = adv.record_holding_action(hid, "take_profit", 22.50, 1000, trade_date="2026-12-12")
    assert ok_tp

    # 止损清仓剩余 500股 @ 19.50元 -> 实现亏损 (19.50 - 20.50) * 500 = -500.00，档案应变为 closed
    ok_sl, _ = adv.record_holding_action(hid, "stop_loss", 19.50, 500, trade_date="2026-12-13")
    assert ok_sl
    h_end = db.query_one("SELECT * FROM user_holdings WHERE id=?", (hid,))
    assert h_end["status"] == "closed" and h_end["qty"] == 0

    # 3. 校验分离统计：2笔平仓（1盈2000、1亏-500）-> 胜率 50%, 总盈亏 +1500, 最大回撤 500
    sep1 = ev.separate_performance_summary()
    ua = sep1["user_actual"]
    assert ua["total_records"] == 4  # buy + add + take_profit + stop_loss
    assert ua["closed_count"] == 2
    assert ua["win_rate"] == 50.0
    assert ua["total_pnl"] == 1500.0
    assert ua["avg_win"] == 2000.0
    assert ua["avg_loss"] == -500.0
    assert ua["max_drawdown_amt"] == 500.0
    # 模拟账户仍为 0 笔，未混淆
    assert sep1["paper_trading"]["total_records"] == 0
    db.close()
