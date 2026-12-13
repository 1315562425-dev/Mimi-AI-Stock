"""自动驾驶与个人持仓顾问全面单元测试（覆盖 14 项验收场景）。"""
from __future__ import annotations

import numpy as np
import pandas as pd

from ai.engine import AIAnalyzer
from ai.llm_client import LLMClient
from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from strategies.autopilot import AutopilotEngine, evaluate_pre_buy_state
from strategies.position_advisor import PositionAdvisor


class _AdvMockProvider:
    def __init__(self, cur_price: float = 22.0, data_type: str = "delayed"):
        self.cur_price = cur_price
        self.data_type = data_type

    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def stock_list(self):
        df = pd.DataFrame([
            {"code": "002708", "name": "光洋股份"},
            {"code": "600519", "name": "贵州茅台"},
            {"code": "000001", "name": "平安银行"},
        ])
        return DataResult(df=df, source="mock", dataset="list", data_type="snapshot")

    def index_spot(self, is_trading_day=True):
        df = pd.DataFrame([{"code": "000001", "name": "上证指数", "price": 3629.0, "pct_chg": 0.6, "change": 20.0, "amount": 5e11}])
        return DataResult(df=df, source="mock", dataset="idx", data_type=self.data_type, status_label="延迟")

    def market_activity(self):
        df = pd.DataFrame([{"up": 3100, "down": 1600, "flat": 100, "limit_up": 65, "limit_down": 5}])
        return DataResult(df=df, source="mock", dataset="act", data_type="snapshot")

    def spot(self, is_trading_day=True):
        df = pd.DataFrame([
            {"code": "002708", "name": "光洋股份", "price": self.cur_price, "pct_chg": 2.0, "amount": 3e8, "prev_close": 21.5},
            {"code": "000001", "name": "平安银行", "price": 12.2, "pct_chg": 1.0, "amount": 4e8, "prev_close": 12.0},
        ])
        return DataResult(df=df, source="mock", dataset="spot", data_type=self.data_type,
                          status_label="实时" if self.data_type == "realtime" else "延迟")

    def daily_hist(self, code, start, end, adjust="qfq"):
        n = 60
        dates = pd.date_range("2026-09-15", periods=n, freq="B").strftime("%Y-%m-%d")
        close = np.linspace(19.0, 21.5, n)
        df = pd.DataFrame({
            "date": dates, "open": close - 0.1, "high": close + 0.2,
            "low": close - 0.2, "close": close, "volume": np.full(n, 2e6),
            "amount": close * 2e6, "turnover": 4.0, "pct_chg": 1.0,
        })
        return DataResult(df=df, source="mock", dataset="hist", data_type="history")

    def intraday_hist(self, code, period="5", is_trading_day=True):
        return DataResult(df=pd.DataFrame(), source="mock", dataset="min5", data_type="history", ok=False, error="无分钟线")


def test_holdings_lifecycle_and_advisor():
    db = Database(":memory:")
    prov = _AdvMockProvider(cur_price=22.0)
    repo = MarketRepository(db, provider=prov)
    ai = AIAnalyzer(db, client=LLMClient({"provider": "rule"}))
    adv = PositionAdvisor(repo, db, ai)

    # 1. 手动录入多只持仓
    ok1, _, _ = adv.add_holding("光洋股份", 21.48, 1400, buy_date="2026-12-10")
    ok2, _, _ = adv.add_holding("000001", 12.00, 500, buy_date="2026-12-10")
    assert ok1 and ok2
    holdings = adv.list_holdings("open")
    assert len(holdings) == 2

    # 2. 文本识别与截图未配置Key拒编造
    parsed = adv.parse_holding_text("光洋股份 002708 21.48 1400 2026-12-10")
    assert len(parsed) == 1 and parsed[0]["code"] == "002708" and parsed[0]["qty"] == 1400
    ok_img, _, img_msg = adv.parse_holding_screenshot("nonexistent.png")
    assert not ok_img

    # 3. 继续持有与7要素解释
    h_gy = [h for h in holdings if h["code"] == "002708"][0]
    d_hold = adv.evaluate_holding(h_gy)
    assert "继续持有" in d_hold["conclusion"]
    for k in ("conclusion", "op_price", "reason", "trigger_cond", "reverse_cond", "risk_hint", "next_step"):
        assert d_hold[k]

    # 4. 上涨触发第一止盈减仓 / 第二止盈
    prov.cur_price = h_gy["take_profit1"] + 0.1
    repo.clear_cache()
    d_tp1 = adv.evaluate_holding(h_gy)
    assert "减仓" in d_tp1["conclusion"] or "止盈" in d_tp1["conclusion"]

    # 5. 下跌触发止损 & 禁止补仓
    prov.cur_price = h_gy["stop_loss"] - 0.5
    repo.clear_cache()
    d_sl = adv.evaluate_holding(h_gy)
    assert "止损" in d_sl["conclusion"] and "禁止" in d_sl["reason"]

    # 6. 持仓超5日 -> 计划失效重估
    h_old = dict(h_gy)
    h_old["buy_date"] = "2026-11-20"
    prov.cur_price = 21.6
    repo.clear_cache()
    d_exp = adv.evaluate_holding(h_old)
    assert "失效" in d_exp["conclusion"]

    # 7. 自然语言持仓顾问（含数量 vs 不含数量）
    qa1 = adv.ask_advisor("我买入了光洋股份，成本21.48元，1400股，现在应该加仓吗？")
    assert qa1["ok"] and "1400" in qa1["text"] and "操作结论" in qa1["text"]
    qa2 = adv.ask_advisor("贵州茅台成本1500元，跌到1400元怎么办？")
    assert qa2["ok"] and "未提供具体持股数量" in qa2["text"]
    db.close()


def test_pre_buy_state_machine_and_watchlist():
    # 延迟行情禁止触发 C:买入条件确认
    st_delayed = evaluate_pre_buy_state(
        ref_close=10.0, current_price=10.2, prev_close=9.9, code="600001", name="样本",
        entry_low=9.9, entry_high=10.25, stop_loss=9.5, take_profit=11.0,
        data_usable=True, data_status="延迟",
    )
    assert st_delayed["state_code"] in ("A", "B")

    # 价格超过上沿 -> D:不追高
    st_chase = evaluate_pre_buy_state(
        ref_close=10.0, current_price=10.5, prev_close=9.9, code="600001", name="样本",
        entry_low=9.9, entry_high=10.2, stop_loss=9.5, take_profit=11.0,
        data_usable=True, data_status="实时",
    )
    assert st_chase["state_code"] == "D"

    # 跌破区间 -> E:跌破买入区间（禁止自动抄底）
    st_below = evaluate_pre_buy_state(
        ref_close=10.0, current_price=9.7, prev_close=9.9, code="600001", name="样本",
        entry_low=9.9, entry_high=10.2, stop_loss=9.5, take_profit=11.0,
        data_usable=True, data_status="实时",
    )
    assert st_below["state_code"] == "E" and "禁止" in st_below["conclusion"]

    # 市场环境恶劣时返回空仓观察，不凑数
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_AdvMockProvider())
    ap = AutopilotEngine(repo, db)
    cands = pd.DataFrame([{"code": "600001", "name": "A", "signal": 1, "score": 85, "close": 10.0,
                           "entry_low": 9.9, "entry_high": 10.2, "stop_loss": 9.5, "take_profit": 11.0}])
    watch, msg = ap.build_tomorrow_watchlist(cands, {"market_ok": True, "allow_trade": False, "advice": "不适合操作"})
    assert watch.empty and "空仓观察" in msg
    db.close()
