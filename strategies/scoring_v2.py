"""实验性 100 分 7 维度股票评分与推荐卡片生成器（不修改正式策略）。

权重分配（总分 100）：
- 趋势与相对强度：25 分
- 量价配合：20 分
- 买入位置与技术形态：20 分
- 板块强度：15 分
- 市场环境：10 分
- 资金流向：5 分
- 风险质量：5 分

评分分级：
- 90~100：重点关注（正式精选）
- 85~89 ：优先关注（正式精选）
- 80~84 ：普通关注（正式精选）
- 75~79 ：候补观察（候补区，不冒充正式精选）
- <75   ：暂不推荐
"""
from __future__ import annotations

import pandas as pd

from core.market_rules import round_price
from strategies.autopilot import evaluate_pre_buy_state

SCORE_VERSION = "exp_100_v1"


def grade_of(score: float) -> str:
    if score >= 90:
        return "重点关注"
    if score >= 85:
        return "优先关注"
    if score >= 80:
        return "普通关注"
    if score >= 75:
        return "候补观察"
    return "暂不推荐"


def score_stock_v2(
    row: pd.Series,
    sector_rank: int | None = None,
    market_advice: str | None = None,
    lhb_net_buy: float | None = None,
    sector_inflow_rank: int | None = None,
    data_status: str = "延迟",
    data_time: str = "",
) -> dict:
    """基于真实指标与市场上下文计算 100 分制 7 维度得分。缺失项目如实标记且给 0 分，不虚构。"""
    bonus: list[str] = []
    deduct: list[str] = []
    missing: list[str] = []

    close = float(row.get("close") or 0)
    high = float(row.get("high") or close)
    low = float(row.get("low") or close)
    ma5 = row.get("ma5")
    ma10 = row.get("ma10")
    ma20 = row.get("ma20")
    ma60 = row.get("ma60")
    ma20_slope = row.get("ma20_slope")
    vol_r = row.get("vol_ratio5")
    turnover = row.get("turnover")
    amount = float(row.get("amount") or 0)
    dif = row.get("dif")
    dea = row.get("dea")
    macd_v = row.get("macd")
    rsi14 = row.get("rsi14")
    high20_prev = row.get("high20_prev")
    ret5 = row.get("ret5")
    ret20 = row.get("ret20")
    close_pos = row.get("close_pos")
    atr14 = row.get("atr14")

    if close <= 0 or pd.isna(ma20):
        return {
            "score": 0.0, "grade": "暂不推荐", "tier": "rejected", "qualified": False, "is_backup": False,
            "dims": {"趋势": (0.0, 25), "量价": (0.0, 20), "买入位置": (0.0, 20),
                     "板块": (0.0, 15), "市场环境": (0.0, 10), "资金": (0.0, 5), "风险质量": (0.0, 5)},
            "bonus_reasons": [], "deduct_reasons": ["历史K线不足20日"], "missing_items": ["日线指标"],
            "completeness_pct": 0.0, "score_version": SCORE_VERSION,
        }

    # 1. 趋势与相对强度 (25分)
    trend = 0.0
    if not pd.isna(ma5) and not pd.isna(ma10):
        if close > ma5 > ma10 > ma20:
            trend += 13.0
            bonus.append("均线多头排列(+13)")
        elif close > ma20 and ma5 > ma20:
            trend += 8.0
            bonus.append("站稳20日线(+8)")
    if not pd.isna(ma20_slope) and ma20_slope > 0:
        trend += 4.0
    if not pd.isna(ma60) and close > ma60:
        trend += 4.0
    if not pd.isna(ret20) and ret20 >= 0.05:
        trend += 4.0
        bonus.append(f"20日相对走强{ret20*100:+.1f}%")

    # 2. 量价配合 (20分)
    vol_pts = 0.0
    if not pd.isna(vol_r):
        if 1.25 <= vol_r <= 3.8:
            vol_pts += 10.0
            bonus.append(f"温和放量{vol_r:.1f}倍(+10)")
        elif 1.0 <= vol_r < 1.25:
            vol_pts += 6.0
    else:
        missing.append("量比")
    if amount >= 5e8:
        vol_pts += 5.0
    elif amount >= 1.5e8:
        vol_pts += 3.0
    if not pd.isna(turnover):
        if 3.0 <= turnover <= 18.0:
            vol_pts += 5.0
            bonus.append(f"换手{turnover:.1f}%健康(+5)")
        elif 1.5 <= turnover < 3.0 or 18.0 < turnover <= 25.0:
            vol_pts += 2.5
    else:
        missing.append("换手率")

    # 3. 买入位置与技术形态 (20分)
    pos_pts = 0.0
    if not pd.isna(high20_prev) and high20_prev > 0:
        if close >= high20_prev:
            pos_pts += 8.0
            bonus.append("突破前20日高点(+8)")
        elif close >= high20_prev * 0.97:
            pos_pts += 5.0
    if not pd.isna(dif) and not pd.isna(dea) and not pd.isna(macd_v) and dif > dea and macd_v > 0:
        pos_pts += 6.0
        bonus.append("MACD多头(+6)")
    if not pd.isna(rsi14) and 50 <= rsi14 <= 74:
        pos_pts += 4.0
    if not pd.isna(close_pos) and close_pos >= 0.65:
        pos_pts += 2.0

    # 4. 板块强度 (15分)
    sec_pts = 0.0
    if sector_rank is None:
        missing.append("板块排名")
    else:
        if sector_rank <= 3:
            sec_pts = 15.0
            bonus.append(f"板块热度第{sector_rank}(+15)")
        elif sector_rank <= 10:
            sec_pts = 11.0
            bonus.append(f"板块热度前10(+11)")
        elif sector_rank <= 20:
            sec_pts = 6.0

    # 5. 市场环境 (10分)
    mkt_pts = 0.0
    if not market_advice:
        missing.append("市场环境")
    elif market_advice == "适合操作":
        mkt_pts = 10.0
        bonus.append("市场环境适合(+10)")
    elif market_advice == "谨慎操作":
        mkt_pts = 6.0
    else:
        mkt_pts = 2.0
        deduct.append("大盘环境偏弱(-8)")

    # 6. 资金流向 (5分)
    fund_pts = 0.0
    if lhb_net_buy is None and sector_inflow_rank is None:
        missing.append("资金流向")
    else:
        if (lhb_net_buy or 0) > 0:
            fund_pts += 3.0
            bonus.append("龙虎榜净买(+3)")
        if sector_inflow_rank is not None and sector_inflow_rank <= 10:
            fund_pts += 2.0
            bonus.append("板块资金流入前10(+2)")

    # 7. 风险质量 (5分满分，存在风险项扣分)
    risk_pts = 5.0
    if not pd.isna(ret5) and ret5 > 0.20:
        risk_pts -= 3.0
        deduct.append(f"近5日涨幅{ret5*100:.1f}%偏高(-3)")
    if not pd.isna(rsi14) and rsi14 > 78:
        risk_pts -= 2.0
        deduct.append(f"RSI={rsi14:.0f}超买(-2)")
    if high > low and not pd.isna(close_pos) and close_pos < 0.45:
        risk_pts -= 2.0
        deduct.append("上影线分歧(-2)")
    risk_pts = max(0.0, risk_pts)

    total = round(min(100.0, max(0.0, trend + vol_pts + pos_pts + sec_pts + mkt_pts + fund_pts + risk_pts)), 1)
    grade = grade_of(total)
    # 7 项核心维度中非缺失占比
    dims_valid = 7 - min(4, len([m for m in missing if m in ("量比", "换手率", "板块排名", "市场环境", "资金流向")]))
    completeness = round(dims_valid / 7 * 100, 1)

    # 交易计划价格
    atr_v = float(atr14) if not pd.isna(atr14) else close * 0.03
    stop_dist = max(close * 0.03, min(close * 0.07, atr_v * 1.5))
    entry_low = round_price(close * 0.99)
    entry_high = round_price(close * 1.02)
    sl = round_price(close - stop_dist)
    tp1 = round_price(close + stop_dist * 1.5)
    tp2 = round_price(close + stop_dist * 2.5)

    # 关键数据不完整、流动性不足、风险过高或非实时禁止生成确定性买入信号
    key_missing = ("板块排名" in missing and "市场环境" in missing)
    illiquid = amount < 1.5e8
    high_risk = risk_pts < 2.0
    plan_ok = (sl > 0) and (tp1 > close > sl) and (entry_high >= entry_low > 0)
    can_confirm = (not key_missing) and (not illiquid) and (not high_risk) and plan_ok

    st = evaluate_pre_buy_state(
        ref_close=close, current_price=close, prev_close=close,
        code=str(row.get("code", "")), name=str(row.get("name", "")),
        entry_low=entry_low, entry_high=entry_high, stop_loss=sl, take_profit=tp1,
        ma20=float(ma20), market_allow=(market_advice != "不适合操作"),
        data_usable=can_confirm, data_status=data_status,
        reasons="；".join(bonus[:4]),
    )

    base_ok = can_confirm and (market_advice != "不适合操作") and (close > float(ma20))
    qualified = base_ok and (total >= 80.0)
    is_backup = base_ok and (75.0 <= total < 80.0)
    tier = "formal" if qualified else ("backup" if is_backup else "rejected")

    dims = {
        "趋势": (round(trend, 1), 25),
        "量价": (round(vol_pts, 1), 20),
        "买入位置": (round(pos_pts, 1), 20),
        "板块": (round(sec_pts, 1), 15),
        "市场环境": (round(mkt_pts, 1), 10),
        "资金": (round(fund_pts, 1), 5),
        "风险质量": (round(risk_pts, 1), 5),
    }
    explain_line = "，".join(f"{k}{v[0]:g}/{v[1]}" for k, v in dims.items())

    return {
        "score": total,
        "grade": grade,
        "tier": tier,
        "qualified": qualified,
        "is_backup": is_backup,
        "dims": dims,
        "explain_line": explain_line,
        "bonus_reasons": bonus,
        "deduct_reasons": deduct,
        "missing_items": missing,
        "completeness_pct": completeness,
        "score_version": SCORE_VERSION,
        "data_status": data_status,
        "data_time": data_time,
        "entry_low": entry_low,
        "entry_high": entry_high,
        "tp1": tp1,
        "tp2": tp2,
        "stop_loss": sl,
        "hold_days": "1~5个交易日",
        "breakout_cond": f"放量站稳 {st['breakout_price']} 元且未涨停",
        "pullback_cond": f"缩量回踩 {st['pullback_price']} 元不破企稳",
        "invalid_cond": st["invalid_cond"],
        "state_code": st["state_code"],
        "state_label": st["state_label"],
        "conclusion": st["conclusion"],
        "next_step": st["next_step"],
        "risk_hint": st["risk_hint"],
    }
