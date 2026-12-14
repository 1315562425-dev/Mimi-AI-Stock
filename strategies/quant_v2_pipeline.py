"""咪咪 AI 选股系统 2.0：全市场五层选股漏斗、六大核心策略、潜力股池、安心买入研究与市场环境判断。

严格保护：
- 不修改现有 `strategies/screener.py` 正式评分算法与 80 分门槛。
- 实验评分模型（20/20/15/15/10/10/10）独立运行，绝不自动覆盖正式算法。
- 缺失资金流/公告数据时明确标记缺失，绝不编造。
"""
from __future__ import annotations

import json
from dataclasses import asdict, dataclass, field
from typing import Any

import pandas as pd

from core.market_rules import round_price
from database.db import Database, now_str


@dataclass
class ScanCoverageReport:
    trade_date: str
    total_market_count: int
    scanned_count: int
    failed_count: int
    delayed_count: int
    missing_data_count: int
    filtered_count: int
    final_candidate_count: int
    data_source: str
    data_status: str
    timestamp: str


@dataclass
class StrategyHit:
    strategy_name: str
    score: float
    reason: str
    excluded_reason: str = ""


@dataclass
class SafeBuyAssessment:
    code: str
    name: str
    rating: str          # S / A / B / C（交易条件质量评级，非上涨概率）
    buy_mode: str        # 回踩确认买入 / 突破确认买入 / 趋势持有型 / 暂不符合
    checks: dict[str, dict[str, Any]]
    checks_passed: int
    can_buy: bool
    pause_reason: str
    entry_low: float
    entry_high: float
    stop_loss: float
    take_profit_1: float
    take_profit_2: float
    reward_risk: float


@dataclass
class MarketEnvResult:
    assessed_at: str
    regime_label: str    # 强势市场 / 震荡市场 / 弱势市场 / 高风险市场
    env_score: float
    suggested_min_score: float
    allow_empty_position: bool
    index_summary: str
    total_turnover_yi: float | None
    up_count: int | None
    down_count: int | None
    limit_up_count: int | None
    limit_down_count: int | None
    broken_board_rate_pct: float | None
    sentiment_note: str
    hot_sectors: list[str]
    risk_advice: str


class SixStrategyEngine:
    """六种核心短线策略并行识别：放量突破、强势回踩、底部启动、板块龙头、趋势加速、资金异动。"""

    STRATEGIES = [
        "放量突破",
        "强势回踩",
        "底部启动",
        "板块龙头",
        "趋势加速",
        "资金异动",
    ]

    @classmethod
    def evaluate_row(
        cls,
        row: pd.Series,
        sector_rank: int | None = None,
        sector_pct: float | None = None,
        has_active_flow_data: bool = False,
    ) -> list[StrategyHit]:
        hits: list[StrategyHit] = []
        close = float(row.get("close") or 0)
        high = float(row.get("high") or close)
        low = float(row.get("low") or close)
        open_p = float(row.get("open") or close)
        pct = float(row.get("pct_chg") or 0)
        amount = float(row.get("amount") or 0)
        vr = float(row.get("vol_ratio5") or 1.0) if pd.notna(row.get("vol_ratio5")) else 1.0
        ma5 = float(row.get("ma5") or 0) if pd.notna(row.get("ma5")) else 0.0
        ma10 = float(row.get("ma10") or 0) if pd.notna(row.get("ma10")) else 0.0
        ma20 = float(row.get("ma20") or 0) if pd.notna(row.get("ma20")) else 0.0
        ma60 = float(row.get("ma60") or 0) if pd.notna(row.get("ma60")) else 0.0
        high20_prev = float(row.get("high20_prev") or 0) if pd.notna(row.get("high20_prev")) else 0.0
        turnover = float(row.get("turnover") or 0) if pd.notna(row.get("turnover")) else 0.0

        guard_no_chase = close > 0 and ma20 > 0 and (close / ma20 - 1.0) > 0.16
        upper_shadow = (high - max(open_p, close)) / close if close > 0 else 0.0

        # 1. 放量突破（排除假突破与高位放量滞涨）
        if high20_prev > 0 and close > high20_prev and vr >= 1.3 and amount >= 1.5e8:
            if upper_shadow > 0.035 or pct < 1.5:
                pass  # 排除冲高回落假突破或滞涨
            else:
                hits.append(StrategyHit("放量突破", min(95.0, 74.0 + vr * 4.0), f"收盘突破20日高点{high20_prev:.2f}，放量{vr:.1f}倍"))

        # 2. 强势回踩（趋势良好 + 回踩均线 + 缩量止跌）
        if ma20 > 0 and ma5 > 0 and close > ma20 and ma5 >= ma20:
            near_ma10 = ma10 > 0 and abs(low - ma10) / ma10 <= 0.02 and close >= ma10 * 0.995
            near_ma20 = abs(low - ma20) / ma20 <= 0.02 and close >= ma20
            if (near_ma10 or near_ma20) and vr <= 1.05 and pct >= -1.5:
                hits.append(StrategyHit("强势回踩", 82.0, f"缩量回踩支撑位企稳(量比{vr:.2f})，避免追高"))

        # 3. 底部启动（均线收敛 + 温和放量 + 启动结构，不能只看跌得多）
        if ma5 > 0 and ma10 > 0 and ma20 > 0 and ma60 > 0:
            ma_spread = max(ma5, ma10, ma20) / max(0.01, min(ma5, ma10, ma20)) - 1.0
            if ma_spread <= 0.04 and close > ma20 and 1.2 <= vr <= 2.6 and 1.5 <= pct <= 7.0:
                hits.append(StrategyHit("底部启动", 78.0, f"短中期均线收敛({ma_spread*100:.1f}%)后放量启动"))

        # 4. 板块龙头（所属板块前排 + 个股强于板块 + 流动性好）
        if sector_rank is not None and sector_rank <= 5 and amount >= 3e8:
            rel_ok = (sector_pct is None) or (pct > sector_pct + 1.0)
            if rel_ok and pct > 1.0:
                hits.append(StrategyHit("板块龙头", 84.0, f"板块第{sector_rank}名强势共振，成交{amount/1e8:.1f}亿"))

        # 5. 趋势加速（多头排列 + 量价配合，防止高位加速追涨）
        if ma5 > ma10 > ma20 > ma60 > 0 and not guard_no_chase and vr >= 1.15 and 1.0 <= pct <= 6.5:
            hits.append(StrategyHit("趋势加速", 81.0, "四线多头排列且乖离可控"))

        # 6. 资金异动（成交额/量比/换手异动；不编造主力大单）
        if vr >= 2.0 and amount >= 2.5e8 and turnover >= 4.0 and pct >= 2.0:
            flow_note = "含真实资金流" if has_active_flow_data else "主动资金明细缺失，仅依据量比/成交额"
            hits.append(StrategyHit("资金异动", 77.0, f"量比{vr:.1f}倍·换手{turnover:.1f}%({flow_note})"))

        return hits

    @staticmethod
    def save_strategy_signals(db: Database, trade_date: str, hits_by_code: list[dict[str, Any]], market_regime: str) -> int:
        cnt = 0
        now = now_str()
        for item in hits_by_code:
            for st in item.get("strategies", []):
                db.execute(
                    """
                    INSERT OR IGNORE INTO strategy_signals(
                        trade_date, strategy_name, code, name, price, score,
                        stop_loss, take_profit, market_regime, created_at
                    ) VALUES(?,?,?,?,?,?,?,?,?,?)
                    """,
                    (
                        trade_date, st["strategy_name"], item["code"], item["name"],
                        float(item["price"]), float(st["score"]),
                        float(item.get("stop_loss", 0)), float(item.get("take_profit", 0)),
                        market_regime, now,
                    ),
                )
                cnt += 1
        return cnt

    @staticmethod
    def strategy_performance_stats(db: Database) -> list[dict[str, Any]]:
        rows = db.query("SELECT * FROM strategy_signals ORDER BY trade_date DESC")
        by_st: dict[str, list[dict]] = {}
        for r in rows:
            by_st.setdefault(r["strategy_name"], []).append(dict(r))
        out: list[dict[str, Any]] = []
        for st_name in SixStrategyEngine.STRATEGIES:
            lst = by_st.get(st_name, [])
            settled = [x for x in lst if x.get("ret_1d") is not None]
            r1 = [x["ret_1d"] for x in settled if x.get("ret_1d") is not None]
            r3 = [x["ret_3d"] for x in settled if x.get("ret_3d") is not None]
            r5 = [x["ret_5d"] for x in settled if x.get("ret_5d") is not None]
            mfes = [x["mfe_pct"] for x in settled if x.get("mfe_pct") is not None]
            maes = [x["mae_pct"] for x in settled if x.get("mae_pct") is not None]
            wins = [v for v in r3 if v > 0]
            losses = [v for v in r3 if v <= 0]
            win_rate = round(len(wins) / len(r3) * 100.0, 2) if r3 else 0.0
            pf = round(sum(wins) / abs(sum(losses)), 2) if losses and sum(losses) != 0 else (9.9 if wins else 0.0)
            out.append({
                "strategy": st_name,
                "total_signals": len(lst),
                "settled": len(settled),
                "avg_ret_1d": round(sum(r1) / len(r1), 2) if r1 else 0.0,
                "avg_ret_3d": round(sum(r3) / len(r3), 2) if r3 else 0.0,
                "avg_ret_5d": round(sum(r5) / len(r5), 2) if r5 else 0.0,
                "avg_mfe": round(sum(mfes) / len(mfes), 2) if mfes else 0.0,
                "avg_mae": round(sum(maes) / len(maes), 2) if maes else 0.0,
                "win_rate_pct": win_rate,
                "profit_factor": pf,
            })
        return out


class ExperimentalScorerV2:
    """实验评分模型（20/20/15/15/10/10/10），风险项严格为扣分惩罚，独立于正式模型。"""

    @staticmethod
    def score(row: pd.Series, sector_rank: int | None = None, rs_20d: float = 0.0) -> dict[str, Any]:
        close = float(row.get("close") or 0)
        ma5 = float(row.get("ma5") or 0) if pd.notna(row.get("ma5")) else 0.0
        ma10 = float(row.get("ma10") or 0) if pd.notna(row.get("ma10")) else 0.0
        ma20 = float(row.get("ma20") or 0) if pd.notna(row.get("ma20")) else 0.0
        ma60 = float(row.get("ma60") or 0) if pd.notna(row.get("ma60")) else 0.0
        vr = float(row.get("vol_ratio5") or 1.0) if pd.notna(row.get("vol_ratio5")) else 1.0
        amount = float(row.get("amount") or 0)
        pct = float(row.get("pct_chg") or 0)

        trend = 20.0 if (close > ma5 > ma10 > ma20 > 0) else (12.0 if close > ma20 > 0 else 4.0)
        vol_amt = (12.0 if 1.2 <= vr <= 3.5 else 6.0) + (8.0 if amount >= 3e8 else 4.0)
        sector = 15.0 if (sector_rank and sector_rank <= 5) else (10.0 if (sector_rank and sector_rank <= 15) else 5.0)
        rel_str = 15.0 if rs_20d >= 5.0 else (10.0 if rs_20d > 0 else 4.0)
        capital = 10.0 if amount >= 5e8 else (6.0 if amount >= 1.5e8 else 2.0)
        pattern = 10.0 if (ma60 > 0 and close > ma60 and pct > 0) else 5.0

        # 风险控制（10%基准，风险越大扣分越多，绝不把高风险加分）
        risk_deduct = 0.0
        if ma20 > 0 and (close / ma20 - 1.0) > 0.15:
            risk_deduct += 6.0
        if pct >= 9.0:
            risk_deduct += 4.0
        risk_pts = max(0.0, 10.0 - risk_deduct)

        total = round(min(100.0, max(0.0, trend + vol_amt + sector + rel_str + capital + pattern + risk_pts - risk_deduct)), 1)
        return {
            "exp_score": total,
            "breakdown": {
                "trend_20": trend, "vol_amt_20": vol_amt, "sector_15": sector,
                "rel_strength_15": rel_str, "capital_10": capital, "pattern_10": pattern,
                "risk_ctrl_10": risk_pts, "risk_deduct": risk_deduct,
            },
        }


class SafeBuyResearchEngine:
    """安心买入研究：7项健康检查 + 3种重点买入模式 + S/A/B/C 评级。"""

    @staticmethod
    def assess(
        code: str,
        name: str,
        row: pd.Series,
        trade_plan: dict[str, Any],
        sector_rank: int | None = None,
        rs_diff_pct: float = 0.0,
        has_major_risk: bool = False,
        major_risk_note: str = "",
    ) -> SafeBuyAssessment:
        close = float(row.get("close") or 0)
        ma5 = float(row.get("ma5") or 0) if pd.notna(row.get("ma5")) else 0.0
        ma10 = float(row.get("ma10") or 0) if pd.notna(row.get("ma10")) else 0.0
        ma20 = float(row.get("ma20") or 0) if pd.notna(row.get("ma20")) else 0.0
        vr = float(row.get("vol_ratio5") or 1.0) if pd.notna(row.get("vol_ratio5")) else 1.0
        amount = float(row.get("amount") or 0)
        pct = float(row.get("pct_chg") or 0)

        entry_low = float(trade_plan.get("entry_low") or round_price(close * 0.99))
        entry_high = float(trade_plan.get("entry_high") or round_price(close * 1.02))
        stop_loss = float(trade_plan.get("stop_loss") or round_price(close * 0.95))
        tp1 = float(trade_plan.get("take_profit") or round_price(close * 1.10))
        tp2 = round_price(close + max(0.01, close - stop_loss) * 3.0)
        rr = float(trade_plan.get("reward_risk") or 2.0)

        c1_trend = close > ma20 > 0 and ma5 >= ma20
        c2_vol = amount >= 1e8 and not (vr >= 2.5 and pct < 0)
        c3_sector = (sector_rank is None) or (sector_rank <= 15)
        c4_rs = rs_diff_pct >= -1.0
        bias_ma20 = ((close / ma20 - 1.0) * 100.0) if ma20 > 0 else 0.0
        c5_pos = (close <= entry_high * 1.015) and (bias_ma20 <= 12.0) and (pct < 8.0)
        c6_rr = rr >= 1.8 and stop_loss < close < tp1
        c7_fund = not has_major_risk

        checks = {
            "1_趋势健康": {"ok": c1_trend, "detail": f"现价{close:.2f} vs MA20({ma20:.2f})"},
            "2_量价健康": {"ok": c2_vol, "detail": f"成交{amount/1e8:.2f}亿 · 量比{vr:.2f}"},
            "3_板块健康": {"ok": c3_sector, "detail": f"板块排名 {sector_rank if sector_rank else '未知'}"},
            "4_相对强度": {"ok": c4_rs, "detail": f"相对强度 {rs_diff_pct:+.2f}%"},
            "5_买入位置": {"ok": c5_pos, "detail": f"MA20偏离 {bias_ma20:+.1f}% · 理想上限 {entry_high:.2f}"},
            "6_风险收益": {"ok": c6_rr, "detail": f"盈亏比 {rr:.1f}:1 · 止损 {stop_loss:.2f}"},
            "7_基本风险": {"ok": c7_fund, "detail": major_risk_note if has_major_risk else "未见停牌/退市等重大异常(无独立公告源)"},
        }
        passed = sum(1 for v in checks.values() if v["ok"])

        if not c7_fund:
            rating, buy_mode, can_buy = "C", "暂不符合", False
            pause_reason = f"存在重大基本面/规则风险：{major_risk_note}"
        elif not c5_pos:
            rating, buy_mode, can_buy = "B", "回踩确认买入", False
            pause_reason = f"买入位置偏高（MA20偏离{bias_ma20:+.1f}%），严禁追买"
        elif passed >= 6 and rr >= 2.0 and c1_trend and c5_pos:
            rating = "S"
            buy_mode = "回踩确认买入" if vr <= 1.1 else "突破确认买入"
            can_buy, pause_reason = True, ""
        elif passed >= 5 and c5_pos:
            rating, buy_mode, can_buy, pause_reason = "A", "趋势持有型", True, ""
        elif passed >= 4:
            rating, buy_mode, can_buy, pause_reason = "B", "突破确认买入", False, "需等待价格或量价确认"
        else:
            rating, buy_mode, can_buy, pause_reason = "C", "暂不符合", False, "多项健康检查未通过"

        return SafeBuyAssessment(
            code=code, name=name, rating=rating, buy_mode=buy_mode,
            checks=checks, checks_passed=passed, can_buy=can_buy, pause_reason=pause_reason,
            entry_low=entry_low, entry_high=entry_high, stop_loss=stop_loss,
            take_profit_1=tp1, take_profit_2=tp2, reward_risk=rr,
        )


class FiveLayerFunnel:
    """五层选股漏斗：全市场池 -> 初筛池 -> 重点观察池(20~50) -> Top5 -> 正式精选(<=5)。"""

    @staticmethod
    def record_funnel(
        db: Database,
        trade_date: str,
        total_pool: int,
        stage2_candidates: list[dict[str, Any]],
        top5: list[dict[str, Any]],
        formal_picks: list[dict[str, Any]],
    ) -> dict[str, int]:
        now = now_str()
        focus_pool = stage2_candidates[:50]
        formal_codes = {x["code"] for x in formal_picks}
        top5_codes = {x["code"] for x in top5}

        for idx, item in enumerate(focus_pool):
            code = item["code"]
            layer = 5 if code in formal_codes else (4 if code in top5_codes else 3)
            layer_name = "正式精选" if layer == 5 else ("Top5重点观察" if layer == 4 else "重点观察池")
            db.execute(
                """
                INSERT INTO funnel_pool(
                    trade_date, layer, layer_name, code, name, score, strategies,
                    entered_at, enter_reason, status
                ) VALUES(?,?,?,?,?,?,?,?,?,?)
                """,
                (
                    trade_date, layer, layer_name, code, item.get("name", code),
                    float(item.get("score", 0)), ",".join(item.get("strategy_names", [])),
                    now, item.get("reasons", ""), "active",
                ),
            )
        return {
            "layer1_market": total_pool,
            "layer2_screened": len(stage2_candidates),
            "layer3_focus": len(focus_pool),
            "layer4_top5": len(top5),
            "layer5_formal": len(formal_picks),
        }


class MarketEnvironmentAnalyzer:
    """独立市场环境判断：强势 / 震荡 / 弱势 / 高风险，不伪造缺失的涨跌停数据。"""

    @staticmethod
    def evaluate(
        indices: list[dict[str, Any]],
        hot_sectors: list[dict[str, Any]],
        spot_df: pd.DataFrame | None = None,
    ) -> MarketEnvResult:
        now = now_str()
        idx_parts = []
        turnover_sum = 0.0
        pcts = []
        for idx in indices:
            c = str(idx.get("code", ""))
            n = str(idx.get("name", c))
            p = float(idx.get("price", 0) or 0)
            chg = float(idx.get("pct_chg", 0) or 0)
            amt = float(idx.get("amount", 0) or 0)
            if p > 0:
                idx_parts.append(f"{n} {p:.2f}({chg:+.2f}%)")
                pcts.append(chg)
            if c in {"000001", "399001"}:
                turnover_sum += amt

        up_cnt = down_cnt = lu_cnt = ld_cnt = None
        broken_rate = None
        if spot_df is not None and len(spot_df) >= 100 and "pct_chg" in spot_df.columns:
            s_pct = pd.to_numeric(spot_df["pct_chg"], errors="coerce").dropna()
            up_cnt = int((s_pct > 0).sum())
            down_cnt = int((s_pct < 0).sum())
            lu_cnt = int((s_pct >= 9.8).sum())
            ld_cnt = int((s_pct <= -9.8).sum())
            sent_note = f"真实全市场统计：涨{up_cnt}/跌{down_cnt}，涨停约{lu_cnt}/跌停约{ld_cnt}"
        else:
            sent_note = "全市场涨跌停明细暂未获取（严禁编造情绪数据）"

        avg_pct = sum(pcts) / len(pcts) if pcts else 0.0
        score = 55.0 + avg_pct * 15.0
        if up_cnt is not None and down_cnt is not None and (up_cnt + down_cnt) > 0:
            score += (up_cnt / (up_cnt + down_cnt) - 0.5) * 35.0
        score = round(max(0.0, min(100.0, score)), 1)

        if score >= 70.0:
            label, min_sc, allow_empty = "强势市场", 80.0, False
            advice = "市场环境偏强，可执行正式 80 分精选与安心买入计划。"
        elif score >= 50.0:
            label, min_sc, allow_empty = "震荡市场", 80.0, False
            advice = "震荡分化期，聚焦回踩确认买点，严禁追高。"
        elif score >= 35.0:
            label, min_sc, allow_empty = "弱势市场", 83.0, True
            advice = "弱势市场，提高实际开仓门槛并严格减仓控频。"
        else:
            label, min_sc, allow_empty = "高风险市场", 85.0, True
            advice = "高风险市场环境，建议空仓等待为主，严禁强行买股。"

        sec_names = [f"{s.get('name', '')}({float(s.get('pct_chg', 0)):+.2f}%)" for s in hot_sectors[:5]]
        return MarketEnvResult(
            assessed_at=now,
            regime_label=label,
            env_score=score,
            suggested_min_score=min_sc,
            allow_empty_position=allow_empty,
            index_summary=" | ".join(idx_parts) if idx_parts else "指数行情暂缺失",
            total_turnover_yi=round(turnover_sum / 1e8, 1) if turnover_sum > 0 else None,
            up_count=up_cnt, down_count=down_cnt,
            limit_up_count=lu_cnt, limit_down_count=ld_cnt,
            broken_board_rate_pct=broken_rate,
            sentiment_note=sent_note,
            hot_sectors=sec_names,
            risk_advice=advice,
        )
