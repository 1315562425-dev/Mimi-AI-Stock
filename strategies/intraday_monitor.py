"""盘中实时监控引擎（Stage 2）。

注意：
- 09:15~09:25 集合竞价数据单独标记为 auction，不作为连续竞价成交信号。
- 异动提醒不等于买入信号，严禁仅凭短时涨幅自动下单。
- 行情异常或缺失时停止产生新提醒并明确提示。
"""
from __future__ import annotations

from datetime import datetime, time

import pandas as pd

from core.market_rules import board_of, is_limit_up, is_st, market_status
from data.repository import MarketRepository
from database.db import Database


def intraday_phase(now: datetime | None = None, is_trading_day: bool = True) -> tuple[str, str]:
    """返回 (phase_code, phase_label)。"""
    now = now or datetime.now()
    code, label, _, _ = market_status(now, is_trading_day=is_trading_day)
    if code != "trading":
        return code, label
    t = now.time()
    if time(9, 30) <= t < time(10, 0):
        return "open_scan", "盘中监控中 · 开盘扫描"
    if time(10, 0) <= t <= time(11, 30):
        return "morning", "盘中监控中 · 上午"
    if time(13, 0) <= t < time(14, 30):
        return "afternoon", "盘中监控中 · 午后"
    return "tail", "盘中监控中 · 尾盘"


class IntradayMonitor:
    def __init__(self, repo: MarketRepository, db: Database):
        self.repo = repo
        self.db = db
        self._prev_snap: dict[str, dict] = {}

    def scan(
        self,
        industry_map: dict[str, str] | None = None,
        sector_pct_map: dict[str, float] | None = None,
        now: datetime | None = None,
        min_amount: float = 5e7,
        sim_test: bool = False,
    ) -> dict:
        now = now or datetime.now()
        is_td = self.repo.is_trading_day(now)
        status_code, status_label, can_live, _ = market_status(now, is_trading_day=is_td)
        phase, phase_label = intraday_phase(now, is_trading_day=is_td)
        trade_date = now.strftime("%Y-%m-%d")

        if not can_live and not sim_test:
            return {
                "ok": False, "blocked": True, "sim_test": False,
                "phase": phase, "phase_label": phase_label, "status_label": status_label,
                "alerts": pd.DataFrame(),
                "error": f"当前为【{status_label}】，禁止触发真实盘中异动信号（如需演练请开启模拟测试模式）",
                "source": "--", "data_status": "未触发", "source_time": "",
            }

        spot_res = self.repo.spot(ttl=15)
        if not spot_res.ok or spot_res.empty:
            return {
                "ok": False, "blocked": False, "sim_test": sim_test,
                "phase": phase, "phase_label": phase_label, "status_label": status_label,
                "alerts": pd.DataFrame(), "error": f"行情异常/缺失: {spot_res.error}",
                "source": spot_res.source, "data_status": spot_res.status_label, "source_time": spot_res.source_time,
            }

        # 休市期间严禁将历史行情标为实时
        effective_data_status = "模拟测试(不入库)" if sim_test else spot_res.status_label
        if not is_td and effective_data_status == "实时":
            effective_data_status = "延迟/历史"

        df = spot_res.df.copy()
        df = df[~df["name"].map(is_st)]
        df = df[df["code"].map(board_of) != "bj"]
        df = df[(df["price"] > 2.0) & (df["amount"] >= min_amount)]

        industry_map = industry_map or {}
        sector_pct_map = sector_pct_map or {}
        alerts = []
        ts = now.strftime("%Y-%m-%d %H:%M:%S")

        for _, r in df.iterrows():
            code = str(r["code"]).zfill(6)
            name = str(r["name"])
            price = float(r["price"])
            pct = float(r.get("pct_chg") or 0.0)
            amount = float(r.get("amount") or 0.0)
            high = float(r.get("high") or price)
            low = float(r.get("low") or price)
            open_p = float(r.get("open") or price)
            prev_c = float(r.get("prev_close") or price)
            turnover = float(r["turnover"]) if not pd.isna(r.get("turnover")) else None
            vol_ratio = float(r["volume_ratio"]) if not pd.isna(r.get("volume_ratio")) else None

            sec = industry_map.get(code, "")
            sec_pct = sector_pct_map.get(sec)
            prev = self._prev_snap.get(code)
            delta_pct = (pct - prev["pct"]) if prev else 0.0
            delta_amt = (amount - prev["amount"]) if prev else 0.0

            # 集合竞价阶段仅做竞价异动标记
            if phase == "auction":
                if abs(pct) >= 3.0 and amount >= 1e7:
                    alerts.append(self._make_alert(
                        trade_date, ts, phase, code, name, price, pct, amount, turnover, sec,
                        "集合竞价异动", 60.0, f"竞价涨跌 {pct:+.2f}%，竞价成交额 {amount/1e4:.0f}万",
                        "集合竞价数据非连续竞价成交，严禁直接追买", spot_res.source, effective_data_status,
                    ))
                continue

            tags: list[str] = []
            risks: list[str] = []
            score = 50.0

            # 1. 短时涨幅加速
            if prev and delta_pct >= 1.5:
                tags.append("短时拉升加速")
                score += 12
            # 2. 成交量突放
            if vol_ratio is not None and vol_ratio >= 2.2:
                tags.append(f"量比突放({vol_ratio:.1f})")
                score += 10
            # 3. 成交额快速增加
            if prev and delta_amt >= 3e7:
                tags.append(f"成交额激增(+{delta_amt/1e4:.0f}万)")
                score += 8
            # 4. 日内强势逼近最高/压力突破
            rng = high - low
            close_pos = (price - low) / rng if rng > 0 else 0.5
            if pct >= 3.0 and close_pos >= 0.88 and price > open_p:
                tags.append("日内突破走强")
                score += 10
            # 5. 回踩走强（低点低于开盘或昨收但现价拉回）
            if low < min(open_p, prev_c) and price > open_p * 1.01 and pct >= 2.0:
                tags.append("回踩均价走强")
                score += 8
            # 6 & 7. 板块共振与强于板块
            if sec_pct is not None:
                if sec_pct >= 1.5 and pct >= 3.0:
                    tags.append(f"板块同步走强({sec})")
                    score += 8
                if pct - sec_pct >= 2.5:
                    tags.append("明显强于板块")
                    score += 6
            # 8. 涨停附近强势
            if is_limit_up(price, prev_c, code, name) or (pct >= 7.5 and close_pos >= 0.9):
                tags.append("涨停附近强势")
                score += 10

            # 9. 风险：冲高回落 / 放量滞涨
            upper_shadow_pct = (high - price) / prev_c * 100 if prev_c > 0 else 0.0
            if upper_shadow_pct >= 2.5 and pct < 7.0:
                risks.append(f"冲高回落({upper_shadow_pct:.1f}%)")
                score -= 12
            # 10. 风险：假突破 / 异常宽幅震荡
            amp = rng / prev_c * 100 if prev_c > 0 else 0.0
            if amp >= 8.5 and close_pos < 0.4:
                risks.append("疑似假突破/宽幅分歧")
                score -= 15

            if tags or risks:
                atype = " / ".join(tags) if tags else "风险预警"
                if risks and tags:
                    atype = f"{tags[0]} (含风险)"
                alerts.append(self._make_alert(
                    trade_date, ts, phase, code, name, price, pct, amount, turnover, sec,
                    atype, round(max(0.0, min(100.0, score)), 1),
                    "；".join(tags) if tags else "触发风控异动监测",
                    "；".join(risks) if risks else "异动提醒≠买入信号，需结合日线趋势与2%风控",
                    spot_res.source, effective_data_status,
                ))

        # 更新上一轮快照用于下次增量比较
        self._prev_snap = {
            str(r["code"]).zfill(6): {"pct": float(r.get("pct_chg") or 0.0), "amount": float(r.get("amount") or 0.0)}
            for _, r in df.iterrows()
        }

        out_df = pd.DataFrame(alerts)
        if not out_df.empty:
            out_df = out_df.sort_values(["score", "amount"], ascending=[False, False]).head(50).reset_index(drop=True)
            if not sim_test:
                self.db.executemany(
                    "INSERT INTO intraday_alerts(trade_date,ts,phase,code,name,price,pct_chg,amount,turnover,sector,"
                    "alert_type,score,reason,risk_hint,source,data_status) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    [(
                        r.trade_date, r.ts, r.phase, r.code, r.name, r.price, r.pct_chg, r.amount,
                        None if pd.isna(r.turnover) else r.turnover, r.sector, r.alert_type, r.score,
                        r.reason, r.risk_hint, r.source, r.data_status,
                    ) for r in out_df.itertuples()],
                )
        return {
            "ok": True, "blocked": False, "sim_test": sim_test,
            "phase": phase, "phase_label": phase_label, "status_label": status_label,
            "alerts": out_df, "source": spot_res.source, "data_status": effective_data_status,
            "source_time": spot_res.source_time or spot_res.fetched_at,
            "latency_sec": spot_res.latency_sec, "error": "",
        }

    @staticmethod
    def _make_alert(trade_date, ts, phase, code, name, price, pct, amount, turnover, sector,
                    atype, score, reason, risk_hint, source, data_status) -> dict:
        return {
            "trade_date": trade_date, "ts": ts, "phase": phase, "code": code, "name": name,
            "price": round(price, 2), "pct_chg": round(pct, 2), "amount": amount,
            "turnover": round(turnover, 2) if turnover is not None else None,
            "sector": sector, "alert_type": atype, "score": score,
            "reason": reason, "risk_hint": risk_hint, "source": source, "data_status": data_status,
        }

    def recent_alerts(self, limit: int = 100) -> pd.DataFrame:
        return self.db.query_df("SELECT * FROM intraday_alerts ORDER BY id DESC LIMIT ?", (limit,))
