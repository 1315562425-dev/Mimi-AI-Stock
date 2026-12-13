"""全市场强势股筛选与交易计划生成（V1.0 + V1.1 联动）。

重要原则：
- 选股评分与回测信号共用同一套 `score_latest_bar` / `build_trade_plan` 逻辑，保证实盘模拟与回测一致。
- 所有指标仅使用当日及以前数据，不含任何未来函数。
"""
from __future__ import annotations

import json
from dataclasses import dataclass
from typing import Callable

import numpy as np
import pandas as pd

from config.settings import get_settings
from core.logger import get_logger
from core.market_rules import board_of, is_st, round_price
from data.repository import MarketRepository
from database.db import Database, now_str
from strategies.indicators import add_indicators

log = get_logger("strategies.screener")


@dataclass
class ScreenOutcome:
    trade_date: str
    candidates: pd.DataFrame
    source: str
    data_type: str
    scanned_count: int
    stage1_count: int
    error: str = ""
    final_picks: pd.DataFrame | None = None


def score_latest_bar_detail(
    row: pd.Series,
    sector_rank: int | None = None,
    lhb_net_buy: float = 0.0,
    sector_inflow_rank: int | None = None,
    cfg_strategy: dict | None = None,
) -> dict:
    """按 25/20/20/15/15/5 权重模型对最新 K 线打分（0~100）。
    返回: score, has_signal, reasons, risk_hints, no_buy_reason, sub_scores。
    """
    cfg_strategy = cfg_strategy or get_settings().get("strategy")
    reasons: list[str] = []
    risk_hints: list[str] = []

    close = float(row.get("close") or 0)
    high = float(row.get("high") or close)
    low = float(row.get("low") or close)
    ma5 = row.get("ma5")
    ma10 = row.get("ma10")
    ma20 = row.get("ma20")
    ma60 = row.get("ma60")
    ma20_slope = row.get("ma20_slope")
    vol_ratio = row.get("vol_ratio5")
    turnover = row.get("turnover")
    amount = float(row.get("amount") or 0)
    dif = row.get("dif")
    dea = row.get("dea")
    macd_v = row.get("macd")
    rsi14 = row.get("rsi14")
    high20_prev = row.get("high20_prev")
    ret5 = row.get("ret5")
    close_pos = row.get("close_pos")
    pct = row.get("pct")

    if close <= 0 or pd.isna(ma20):
        return {
            "score": 0.0, "has_signal": False, "reasons": ["历史数据不足20日"],
            "risk_hints": ["K线样本不足"], "no_buy_reason": "历史K线不足20日，无法验证趋势",
            "sub_scores": {"trend": 0, "vol_amt": 0, "sector": 0, "fund_flow": 0, "pattern": 0, "risk_deduct": 0},
        }

    # 1. 趋势强度 (25%)
    trend = 0.0
    if not pd.isna(ma5) and not pd.isna(ma10):
        if close > ma5 > ma10 > ma20:
            trend += 15.0
            reasons.append("短中期均线多头排列")
        elif close > ma20 and ma5 > ma20:
            trend += 9.0
            reasons.append("站稳20日均线")
    if not pd.isna(ma20_slope) and ma20_slope > 0:
        trend += 5.0
    if not pd.isna(ma60) and close > ma60:
        trend += 5.0
        reasons.append("站上60日线")

    # 2. 成交量及成交额 (20%)
    vol_amt = 0.0
    if not pd.isna(vol_ratio):
        if 1.3 <= vol_ratio <= 4.0:
            vol_amt += 10.0
            reasons.append(f"放量{vol_ratio:.1f}倍")
        elif 1.05 <= vol_ratio < 1.3:
            vol_amt += 5.0
    if amount >= 5e8:
        vol_amt += 5.0
    elif amount >= 1.5e8:
        vol_amt += 3.0
    if not pd.isna(turnover):
        if 3.0 <= turnover <= 18.0:
            vol_amt += 5.0
            reasons.append(f"换手率{turnover:.1f}%适中")
        elif 1.5 <= turnover < 3.0 or 18.0 < turnover <= 25.0:
            vol_amt += 2.5
    else:
        vol_amt += 2.5

    # 3. 板块热度 (20%)
    sector_pts = 0.0
    if sector_rank is not None:
        if sector_rank <= 3:
            sector_pts = 20.0
            reasons.append(f"所属行业热度第{sector_rank}")
        elif sector_rank <= 10:
            sector_pts = 14.0
            reasons.append(f"所属行业前10(第{sector_rank})")
        elif sector_rank <= 20:
            sector_pts = 8.0
    else:
        sector_pts = 8.0  # 回测等无板块映射时给中性基准分

    # 4. 资金流向 (15%)
    fund_pts = 0.0
    if lhb_net_buy > 0:
        fund_pts += 8.0
        reasons.append("龙虎榜净买入")
    if sector_inflow_rank is not None and sector_inflow_rank <= 10:
        fund_pts += 7.0
        reasons.append("板块资金净流入前10")
    elif not pd.isna(vol_ratio) and vol_ratio >= 1.2 and (pd.isna(pct) or pct > 0):
        fund_pts += 7.0  # 放量上涨量价资金配合

    # 5. 技术形态 (15%)
    pattern = 0.0
    if not pd.isna(high20_prev) and high20_prev > 0:
        if close >= high20_prev:
            pattern += 6.0
            reasons.append("突破前20日高点")
        elif close >= high20_prev * 0.97:
            pattern += 3.0
    if not pd.isna(dif) and not pd.isna(dea) and not pd.isna(macd_v) and dif > dea and macd_v > 0:
        pattern += 5.0
        reasons.append("MACD多头")
    if not pd.isna(rsi14) and 52 <= rsi14 <= 75:
        pattern += 4.0
        reasons.append(f"RSI={rsi14:.0f}强势")

    # 6. 风险扣分 (5% 基准，极端情况可叠加提示)
    deduct = 0.0
    if not pd.isna(ret5) and ret5 > 0.22:
        deduct += 3.0
        risk_hints.append(f"近5日涨幅{ret5*100:.1f}%偏高，谨防追高")
    if not pd.isna(rsi14) and rsi14 > 80:
        deduct += 2.0
        risk_hints.append(f"RSI14={rsi14:.0f}超买")
    if high > low and not pd.isna(close_pos) and close_pos < 0.45:
        deduct += 2.0
        risk_hints.append("上影线偏长，存在冲高回落分歧")

    raw = trend + vol_amt + sector_pts + fund_pts + pattern - deduct
    score = round(max(0.0, min(100.0, raw)), 1)
    min_score = float(cfg_strategy.get("min_score", 60))
    trend_ok = (close > ma20) and (pd.isna(ma5) or close >= ma5 * 0.985)
    has_signal = score >= min_score and trend_ok

    no_buy = []
    if score < min_score:
        no_buy.append(f"评分{score}低于门槛{min_score}")
    if not trend_ok:
        no_buy.append("未站稳均线支撑")
    if risk_hints:
        no_buy.extend(risk_hints)

    return {
        "score": score,
        "has_signal": has_signal,
        "reasons": reasons,
        "risk_hints": risk_hints,
        "no_buy_reason": "；".join(no_buy) if not has_signal else "",
        "sub_scores": {
            "trend": round(trend, 1),
            "vol_amt": round(vol_amt, 1),
            "sector": round(sector_pts, 1),
            "fund_flow": round(fund_pts, 1),
            "pattern": round(pattern, 1),
            "risk_deduct": round(deduct, 1),
        },
    }


def score_latest_bar(row: pd.Series, sector_rank: int | None = None, lhb_net_buy: float = 0.0,
                     cfg_strategy: dict | None = None) -> tuple[float, bool, list[str]]:
    """兼容接口：返回 (score, has_signal, reasons)。"""
    d = score_latest_bar_detail(row, sector_rank=sector_rank, lhb_net_buy=lhb_net_buy, cfg_strategy=cfg_strategy)
    return d["score"], d["has_signal"], d["reasons"]


def build_trade_plan(row: pd.Series, cfg_strategy: dict | None = None) -> dict:
    """基于 ATR 与波动率生成可验证的买卖计划。"""
    cfg_strategy = cfg_strategy or get_settings().get("strategy")
    close = float(row["close"])
    atr14 = float(row["atr14"]) if not pd.isna(row.get("atr14")) else close * 0.03

    mult = float(cfg_strategy.get("atr_stop_mult", 1.5))
    min_stop = float(cfg_strategy.get("min_stop_pct", 0.03))
    max_stop = float(cfg_strategy.get("max_stop_pct", 0.07))
    rr = float(cfg_strategy.get("reward_risk", 2.0))
    zone_pct = float(cfg_strategy.get("entry_zone_pct", 0.02))

    raw_stop_dist = mult * atr14
    stop_dist = max(close * min_stop, min(close * max_stop, raw_stop_dist))

    entry_low = round_price(close * 0.99)
    entry_high = round_price(close * (1.0 + zone_pct))
    stop_loss = round_price(close - stop_dist)
    take_profit = round_price(close + stop_dist * rr)

    return {
        "ref_close": round_price(close),
        "atr14": round(atr14, 3),
        "entry_low": entry_low,
        "entry_high": entry_high,
        "stop_loss": stop_loss,
        "take_profit": take_profit,
        "stop_pct": round(stop_dist / close * 100, 2),
        "reward_risk": rr,
    }


class StrongStockScreener:
    def __init__(self, repo: MarketRepository, db: Database):
        self.repo = repo
        self.db = db

    def scan(
        self,
        hot_sectors: dict[str, int] | None = None,
        industry_map: dict[str, str] | None = None,
        lhb_map: dict[str, float] | None = None,
        progress: Callable[[int, int, str], None] | None = None,
    ) -> ScreenOutcome:
        cfg_s = get_settings().get("screener")
        cfg_st = get_settings().get("strategy")
        trade_date = self.repo.last_completed_trading_day()

        spot_res = self.repo.spot()
        if not spot_res.ok or spot_res.empty:
            return ScreenOutcome(trade_date, pd.DataFrame(), spot_res.source, spot_res.data_type, 0, 0,
                                 spot_res.error or "全市场行情获取失败")

        df = spot_res.df.copy()
        scanned = len(df)

        # ---- 阶段 1：全市场快速初筛 ----
        if cfg_s.get("exclude_st", True):
            df = df[~df["name"].map(is_st)]
        if cfg_s.get("exclude_bj", True):
            df = df[df["code"].map(board_of) != "bj"]
        if cfg_s.get("exclude_star", False):
            df = df[df["code"].map(board_of) != "star"]
        if cfg_s.get("exclude_chinext", False):
            df = df[df["code"].map(board_of) != "chinext"]

        df = df[
            (df["price"] >= cfg_s.get("min_price", 3.0))
            & (df["price"] <= cfg_s.get("max_price", 80.0))
            & (df["amount"] >= cfg_s.get("min_amount", 1.5e8))
            & (df["pct_chg"] >= cfg_s.get("min_pct", 2.0))
            & (df["pct_chg"] <= cfg_s.get("max_pct", 9.8))
        ]
        # 若快照自带换手率/量比（东财源），也做一次预过滤
        if "turnover" in df.columns and df["turnover"].notna().any():
            df = df[df["turnover"].isna() | (
                (df["turnover"] >= cfg_s.get("min_turnover", 3.0))
                & (df["turnover"] <= cfg_s.get("max_turnover", 25.0))
            )]
        if "volume_ratio" in df.columns and df["volume_ratio"].notna().any():
            df = df[df["volume_ratio"].isna() | (df["volume_ratio"] >= cfg_s.get("min_volume_ratio", 1.2))]

        if df.empty:
            return ScreenOutcome(trade_date, pd.DataFrame(), spot_res.source, spot_res.data_type, scanned, 0,
                                 "初筛后无符合条件的股票，可适当放宽筛选参数")

        # 按 涨幅*成交额 综合排序取前 stage2_count 只进入日线精筛
        df["_pre"] = df["pct_chg"].rank(pct=True) * 0.6 + df["amount"].rank(pct=True) * 0.4
        stage1 = df.sort_values("_pre", ascending=False).head(int(cfg_s.get("stage2_count", 60))).reset_index(drop=True)
        n1 = len(stage1)

        industry_map = industry_map or {}
        hot_sectors = hot_sectors or {}
        lhb_map = lhb_map or {}
        hist_days = int(cfg_s.get("history_days", 120))

        # ---- 阶段 2：历史日线技术面精筛与评分 ----
        rows = []
        for idx, rec in stage1.iterrows():
            code = str(rec["code"]).zfill(6)
            name = str(rec["name"])
            if progress:
                progress(idx + 1, n1, f"正在分析 {code} {name} ({idx + 1}/{n1})")
            hist = self.repo.get_hist(code, days=hist_days)
            if hist.empty or len(hist) < 25:
                continue

            # 若处于盘中或当日快照比缓存最新日期更新，则用快照合成今日 K 线参与指标计算（不写入历史库）
            today_str = pd.Timestamp.now().strftime("%Y-%m-%d")
            if spot_res.data_type == "realtime" and hist["date"].iloc[-1] < today_str and rec["open"] > 0:
                snap_bar = pd.DataFrame([{
                    "date": today_str,
                    "open": float(rec["open"]),
                    "high": float(rec["high"]),
                    "low": float(rec["low"]),
                    "close": float(rec["price"]),
                    "volume": float(rec["volume"]),
                    "amount": float(rec["amount"]),
                    "turnover": float(rec["turnover"]) if not pd.isna(rec.get("turnover")) else float("nan"),
                    "pct_chg": float(rec["pct_chg"]),
                }])
                hist = pd.concat([hist, snap_bar], ignore_index=True)

            ind = add_indicators(hist)
            last = ind.iloc[-1]
            sec = industry_map.get(code, "")
            sec_rank = hot_sectors.get(sec)
            lhb_buy = float(lhb_map.get(code, 0.0))

            detail = score_latest_bar_detail(last, sector_rank=sec_rank, lhb_net_buy=lhb_buy, cfg_strategy=cfg_st)
            sc, sig, reasons = detail["score"], detail["has_signal"], detail["reasons"]
            plan = build_trade_plan(last, cfg_strategy=cfg_st)

            turnover_val = last.get("turnover")
            if pd.isna(turnover_val) and not pd.isna(rec.get("turnover")):
                turnover_val = float(rec["turnover"])

            rows.append({
                "trade_date": str(last["date"]),
                "code": code,
                "name": name,
                "score": sc,
                "signal": int(sig),
                "close": round_price(float(last["close"])),
                "pct_chg": round(float(rec["pct_chg"]), 2),
                "turnover": round(float(turnover_val), 2) if not pd.isna(turnover_val) else None,
                "amount": float(rec["amount"]),
                "vol_ratio": round(float(last["vol_ratio5"]), 2) if not pd.isna(last.get("vol_ratio5")) else None,
                "rsi14": round(float(last["rsi14"]), 1) if not pd.isna(last.get("rsi14")) else None,
                "sector": sec,
                "sector_rank": sec_rank,
                "stop_loss": plan["stop_loss"],
                "take_profit": plan["take_profit"],
                "entry_low": plan["entry_low"],
                "entry_high": plan["entry_high"],
                "hold_days": "1~5日",
                "reasons": "；".join(reasons),
                "risk_hint": "；".join(detail["risk_hints"]) if detail["risk_hints"] else "严格执行止损与2%风控",
                "no_buy_reason": detail["no_buy_reason"],
                "sub_scores": detail["sub_scores"],
                "data_source": spot_res.source,
                "data_time": spot_res.source_time or spot_res.fetched_at,
                "plan": plan,
            })

        if not rows:
            return ScreenOutcome(trade_date, pd.DataFrame(), spot_res.source, spot_res.data_type, scanned, n1,
                                 "阶段2日线数据不足或全部获取失败")

        out = pd.DataFrame(rows).sort_values(["signal", "score", "amount"], ascending=[False, False, False]).reset_index(drop=True)
        out["rank"] = out.index + 1
        actual_date = str(out["trade_date"].iloc[0])

        # ---- 阶段 3：最终精选（最多 5 只，不达标不凑数，允许 <3 或 0 只） ----
        final_picks = out[(out["signal"] == 1) & (out["score"] >= float(cfg_st.get("min_score", 60)))].head(5).reset_index(drop=True)

        ts = now_str()
        with self.db.transaction() as c:
            c.execute("DELETE FROM candidates WHERE trade_date=?", (actual_date,))
            c.executemany(
                "INSERT INTO candidates(trade_date,code,name,score,rank,close,pct_chg,turnover,amount,sector,signal,details,created_at) "
                "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",
                [(
                    actual_date, r["code"], r["name"], r["score"], int(r["rank"]),
                    r["close"], r["pct_chg"], r["turnover"], r["amount"], r["sector"], r["signal"],
                    json.dumps({"reasons": r["reasons"], "plan": r["plan"],
                                "vol_ratio": r["vol_ratio"], "rsi14": r["rsi14"]}, ensure_ascii=False),
                    ts,
                ) for _, r in out.iterrows()],
            )
        return ScreenOutcome(actual_date, out, spot_res.source, spot_res.data_type, scanned, n1,
                             final_picks=final_picks)

    def load_cached(self, trade_date: str | None = None) -> pd.DataFrame:
        if not trade_date:
            row = self.db.query_one("SELECT MAX(trade_date) AS d FROM candidates")
            if not row or not row["d"]:
                return pd.DataFrame()
            trade_date = row["d"]
        df = self.db.query_df("SELECT * FROM candidates WHERE trade_date=? ORDER BY rank", (trade_date,))
        if df.empty:
            return df
        plans = []
        reasons = []
        for s in df["details"]:
            try:
                d = json.loads(s or "{}")
            except Exception:
                d = {}
            plans.append(d.get("plan", {}))
            reasons.append(d.get("reasons", ""))
        df["reasons"] = reasons
        df["stop_loss"] = [p.get("stop_loss") for p in plans]
        df["take_profit"] = [p.get("take_profit") for p in plans]
        df["entry_low"] = [p.get("entry_low") for p in plans]
        df["entry_high"] = [p.get("entry_high") for p in plans]
        return df
