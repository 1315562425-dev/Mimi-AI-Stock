"""实验性 100 分 7 维度评分与股票推荐卡片单元测试（覆盖 10 项测试要求）。"""
from __future__ import annotations

import pandas as pd

from strategies.scoring_v2 import SCORE_VERSION, grade_of, score_stock_v2


def test_scoring_v2_weights_and_grades():
    # 1 & 2. 满分权重校验：25 + 20 + 20 + 15 + 10 + 5 + 5 = 100
    row = pd.Series({
        "code": "600933", "name": "爱柯迪", "close": 16.43, "high": 16.50, "low": 15.60,
        "ma5": 15.8, "ma10": 15.2, "ma20": 14.5, "ma60": 13.5, "ma20_slope": 0.03,
        "vol_ratio5": 2.0, "turnover": 6.5, "amount": 6e8,
        "dif": 0.4, "dea": 0.2, "macd": 0.4, "rsi14": 62.0,
        "high20_prev": 16.0, "ret5": 0.08, "ret20": 0.15, "close_pos": 0.92, "atr14": 0.45,
    })
    res = score_stock_v2(
        row, sector_rank=2, market_advice="适合操作",
        lhb_net_buy=2e7, sector_inflow_rank=3, data_status="实时", data_time="2026-12-11 15:00:00",
    )
    assert res["score"] == 100.0
    assert res["grade"] == "重点关注"
    assert res["qualified"]
    assert res["completeness_pct"] == 100.0
    assert res["score_version"] == SCORE_VERSION
    # 9. 买入区间、止损、止盈价格合理
    assert res["entry_low"] <= row["close"] <= res["entry_high"]
    assert res["stop_loss"] < row["close"] < res["tp1"] < res["tp2"]

    # 3. 5档评分等级边界
    assert grade_of(90) == "重点关注"
    assert grade_of(86) == "优先关注"
    assert grade_of(81) == "普通关注"
    assert grade_of(77) == "候补观察"
    assert grade_of(74.9) == "暂不推荐"

    # 4. 75~79 分进入候补观察区，不进入正式精选
    row_backup = row.copy()
    row_backup["high20_prev"] = 18.0
    row_backup["ret20"] = 0.01
    res_b = score_stock_v2(row_backup, sector_rank=8, market_advice="谨慎操作", lhb_net_buy=None, sector_inflow_rank=None)
    assert 75.0 <= res_b["score"] < 80.0
    assert res_b["grade"] == "候补观察"
    assert res_b["tier"] == "backup" and res_b["is_backup"] and not res_b["qualified"]


def test_scoring_v2_missing_data_and_delayed_safety():
    row = pd.Series({
        "code": "000001", "name": "平安银行", "close": 12.10, "high": 12.15, "low": 11.95,
        "ma5": 12.0, "ma10": 11.9, "ma20": 11.7, "ma60": 11.5, "ma20_slope": 0.01,
        "vol_ratio5": float("nan"), "turnover": float("nan"), "amount": 2e8,
        "dif": 0.1, "dea": 0.05, "macd": 0.1, "rsi14": 55.0,
        "high20_prev": 12.2, "ret5": 0.03, "ret20": 0.04, "close_pos": 0.75, "atr14": 0.25,
    })
    # 3. 关键数据缺失时标记缺失项，不虚构分数，不得进入最终精选
    res_miss = score_stock_v2(row, sector_rank=None, market_advice=None, lhb_net_buy=None, data_status="延迟")
    assert "板块排名" in res_miss["missing_items"]
    assert "市场环境" in res_miss["missing_items"]
    assert res_miss["completeness_pct"] < 100.0
    assert not res_miss["qualified"]
    assert res_miss["state_code"] == "G"

    # 4. 延迟行情禁止产生确定性买入信号(C)
    res_delay = score_stock_v2(row, sector_rank=2, market_advice="适合操作", lhb_net_buy=1e7, data_status="延迟")
    assert res_delay["state_code"] != "C"
