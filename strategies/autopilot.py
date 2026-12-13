"""自动驾驶引擎：市场环境分级、3~5只精选观察名单、买入前决策状态机(A~G)与7要素解释。"""
from __future__ import annotations

import pandas as pd

from config.settings import get_settings
from core.market_rules import is_limit_up, round_price
from data.repository import MarketRepository
from database.db import Database, now_str
from risk.manager import RiskManager

PRE_BUY_STATES = {
    "A": "等待买入",
    "B": "进入买入区间",
    "C": "买入条件确认",
    "D": "不追高",
    "E": "跌破买入区间",
    "F": "交易计划失效",
    "G": "重新评估",
}


def evaluate_pre_buy_state(
    ref_close: float,
    current_price: float,
    prev_close: float,
    code: str,
    name: str,
    entry_low: float,
    entry_high: float,
    stop_loss: float,
    take_profit: float,
    ma20: float | None = None,
    market_allow: bool = True,
    data_usable: bool = True,
    data_status: str = "延迟",
    total_equity: float = 10000.0,
    avail_cash: float = 10000.0,
    reasons: str = "",
) -> dict:
    """买入前决策状态机（A~G），输出完整买卖计划与7要素解释。"""
    rm = RiskManager()
    qty = rm.calc_position_size(total_equity, avail_cash, entry_high, stop_loss)
    pos_pct = round(qty * entry_high / total_equity * 100, 1) if total_equity > 0 else 0.0
    max_loss = round(qty * max(0.01, entry_high - stop_loss), 2)
    rr = round((take_profit - ref_close) / max(0.01, ref_close - stop_loss), 2)
    breakout_p = round_price(ref_close * 1.015)
    pullback_p = round_price(entry_low)

    if not data_usable or current_price <= 0:
        return {
            "state_code": "G", "state_label": PRE_BUY_STATES["G"],
            "conclusion": "数据异常或不足，暂停判断并等待重新评估",
            "op_price": "--",
            "reason": f"当前行情状态为【{data_status}】，无法验证最新有效价格与成交条件。",
            "trigger_cond": "等待行情恢复正常且通过有效性校验",
            "reverse_cond": "行情恢复后重新计算区间与风控参数",
            "risk_hint": "行情异常期间强行下单极易发生滑点与错误成交。",
            "next_step": "保持观望，点击刷新行情或等待交易时段恢复。",
            "entry_zone": f"{entry_low} ~ {entry_high}", "breakout_price": breakout_p,
            "pullback_price": pullback_p, "stop_loss": stop_loss, "take_profit": take_profit,
            "qty": 0, "pos_pct": 0.0, "max_loss": 0.0, "reward_risk": rr,
            "no_buy_reason": "行情数据异常/缺失", "invalid_cond": f"跌破 {stop_loss} 元或大盘转弱",
        }

    if not market_allow or current_price <= stop_loss or (ma20 and current_price < ma20 * 0.97):
        why = "大盘环境恶劣不适合开新仓" if not market_allow else f"现价 {current_price:.2f} 已跌破止损/关键支撑 {stop_loss:.2f}"
        return {
            "state_code": "F", "state_label": PRE_BUY_STATES["F"],
            "conclusion": "交易计划失效，放弃本次买入",
            "op_price": f"止损失效线 {stop_loss:.2f}",
            "reason": why,
            "trigger_cond": "触发计划失效条件，立即停止执行原买入计划",
            "reverse_cond": "只有重新站上20日均线且大盘环境转强后才可重新评估",
            "risk_hint": "逆势或破位买入极易扩大亏损。",
            "next_step": "将该股移出今日买入队列，保持空仓等待。",
            "entry_zone": f"{entry_low} ~ {entry_high}", "breakout_price": breakout_p,
            "pullback_price": pullback_p, "stop_loss": stop_loss, "take_profit": take_profit,
            "qty": 0, "pos_pct": 0.0, "max_loss": 0.0, "reward_risk": rr,
            "no_buy_reason": why, "invalid_cond": f"跌破 {stop_loss} 元或大盘转弱",
        }

    if is_limit_up(current_price, prev_close, code, name) or current_price > entry_high:
        is_lu = is_limit_up(current_price, prev_close, code, name)
        why = f"当前已涨停({current_price:.2f})无法合理成交" if is_lu else f"现价 {current_price:.2f} 高于买入区间上沿 {entry_high:.2f}"
        return {
            "state_code": "D", "state_label": PRE_BUY_STATES["D"],
            "conclusion": "不追高，放弃追买",
            "op_price": f"仅限回落至 {entry_low:.2f} ~ {entry_high:.2f} 区间",
            "reason": f"{why}，追高会压缩盈亏比并放大回撤风险。",
            "trigger_cond": f"价格回落至 {entry_low:.2f} ~ {entry_high:.2f} 且缩量企稳",
            "reverse_cond": "若持续强势封板或脱离区间，则放弃本轮机会",
            "risk_hint": "高位追涨容易遭遇次日低开或冲高回落。",
            "next_step": "切勿追高下单，等待回踩确认或换其他观察标的。",
            "entry_zone": f"{entry_low} ~ {entry_high}", "breakout_price": breakout_p,
            "pullback_price": pullback_p, "stop_loss": stop_loss, "take_profit": take_profit,
            "qty": qty, "pos_pct": pos_pct, "max_loss": max_loss, "reward_risk": rr,
            "no_buy_reason": why, "invalid_cond": f"跌破 {stop_loss} 元",
        }

    if current_price < entry_low:
        return {
            "state_code": "E", "state_label": PRE_BUY_STATES["E"],
            "conclusion": "跌破买入区间，暂不买入（禁止自动抄底）",
            "op_price": f"观察支撑 {stop_loss:.2f} ~ {entry_low:.2f}",
            "reason": f"现价 {current_price:.2f} 低于理想买入下沿 {entry_low:.2f}，需区分正常回踩还是趋势破坏。",
            "trigger_cond": f"企稳并重新站回 {entry_low:.2f} 上方且放量确认",
            "reverse_cond": f"若继续跌破止损线 {stop_loss:.2f}，计划立即作废",
            "risk_hint": "下跌途中盲目抄底容易接飞刀；A股T+1当日买入无法止损。",
            "next_step": "严禁左侧抄底，耐心等待企稳信号或放弃该股。",
            "entry_zone": f"{entry_low} ~ {entry_high}", "breakout_price": breakout_p,
            "pullback_price": pullback_p, "stop_loss": stop_loss, "take_profit": take_profit,
            "qty": 0, "pos_pct": 0.0, "max_loss": 0.0, "reward_risk": rr,
            "no_buy_reason": "价格跌破买入区间，尚未企稳", "invalid_cond": f"跌破 {stop_loss} 元",
        }

    # 价格位于 [entry_low, entry_high]
    if data_status == "实时" and current_price >= breakout_p and qty >= 100:
        return {
            "state_code": "C", "state_label": PRE_BUY_STATES["C"],
            "conclusion": f"买入条件确认，可按计划模拟买入 {qty} 股",
            "op_price": f"{current_price:.2f}（区间 {entry_low:.2f} ~ {entry_high:.2f}）",
            "reason": f"满足放量突破/强支撑条件（{reasons[:60]}），且位于合理买入区间，盈亏比 {rr}:1。",
            "trigger_cond": f"现价站稳 {breakout_p:.2f} 且未涨停",
            "reverse_cond": f"买入后若收盘跌破 {stop_loss:.2f}，次日严格止损（T+1）",
            "risk_hint": f"最大计划亏损约 {max_loss:.2f} 元（占账户约2%），受T+1限制当日不可卖出。",
            "next_step": f"按2%风控买入 {qty} 股（占仓位 {pos_pct:.1f}%），同时挂好止损 {stop_loss:.2f} 与止盈 {take_profit:.2f}。",
            "entry_zone": f"{entry_low} ~ {entry_high}", "breakout_price": breakout_p,
            "pullback_price": pullback_p, "stop_loss": stop_loss, "take_profit": take_profit,
            "qty": qty, "pos_pct": pos_pct, "max_loss": max_loss, "reward_risk": rr,
            "no_buy_reason": "若突发放量滞涨或大盘急跌则取消", "invalid_cond": f"跌破 {stop_loss} 元",
        }

    return {
        "state_code": "B" if entry_low <= current_price <= entry_high else "A",
        "state_label": PRE_BUY_STATES["B"] if entry_low <= current_price <= entry_high else PRE_BUY_STATES["A"],
        "conclusion": "进入买入区间，等待走势确认（休市/延迟数据不触发即时买单）",
        "op_price": f"买入区间 {entry_low:.2f} ~ {entry_high:.2f}（突破参考 {breakout_p:.2f} / 回踩参考 {pullback_p:.2f}）",
        "reason": f"候选标的评分达标（{reasons[:60]}），当前为【{data_status}】，需在真实交易时段确认承接后再介入。",
        "trigger_cond": f"交易时段内放量站稳 {breakout_p:.2f} 或缩量回踩 {pullback_p:.2f} 不破",
        "reverse_cond": f"高开超过 {entry_high:.2f} 放弃追高；跌破 {stop_loss:.2f} 计划失效",
        "risk_hint": f"若单笔按 {qty} 股计算，最大计划亏损约 {max_loss:.2f} 元。",
        "next_step": "加入明日重点观察，等待开盘后按条件触发。",
        "entry_zone": f"{entry_low} ~ {entry_high}", "breakout_price": breakout_p,
        "pullback_price": pullback_p, "stop_loss": stop_loss, "take_profit": take_profit,
        "qty": qty, "pos_pct": pos_pct, "max_loss": max_loss, "reward_risk": rr,
        "no_buy_reason": f"非实时确认状态({data_status})或尚未确认承接", "invalid_cond": f"跌破 {stop_loss} 元",
    }


class AutopilotEngine:
    def __init__(self, repo: MarketRepository, db: Database):
        self.repo = repo
        self.db = db

    def assess_today_market(self) -> dict:
        idx = self.repo.index_spot(ttl=20)
        act = self.repo.market_activity(ttl=60)
        if not idx.ok or idx.empty:
            return {
                "market_ok": False, "advice": "不适合操作", "risk_level": "高", "allow_trade": False,
                "reason": f"行情接口异常({idx.error})，禁止交易",
                "source": idx.source, "data_time": idx.fetched_at, "status_label": "缺失",
            }
        sh = idx.df[idx.df["code"] == "000001"].iloc[0] if (idx.df["code"] == "000001").any() else idx.df.iloc[0]
        sh_pct = float(sh.get("pct_chg") or 0.0)
        up = float(act.df.iloc[0]["up"]) if (act.ok and not act.empty) else 0.0
        down = float(act.df.iloc[0]["down"]) if (act.ok and not act.empty) else 0.0
        dt = float(act.df.iloc[0]["limit_down"]) if (act.ok and not act.empty) else 0.0

        if sh_pct <= -1.2 or dt >= 25 or (up + down > 0 and up / (up + down) < 0.28):
            advice, risk, allow = "不适合操作", "高", False
            why = f"上证 {sh_pct:+.2f}%，跌停 {int(dt)} 家，赚钱效应恶劣，建议空仓防守"
        elif sh_pct >= 0.3 and up > down and dt <= 10:
            advice, risk, allow = "适合操作", "低", True
            why = f"上证 {sh_pct:+.2f}%，涨 {int(up)} / 跌 {int(down)}，结构偏强可精选出击"
        else:
            advice, risk, allow = "谨慎操作", "中", True
            why = f"上证 {sh_pct:+.2f}%，市场震荡分化，仅轻仓关注高分前排"

        return {
            "market_ok": True, "advice": advice, "risk_level": risk, "allow_trade": allow,
            "reason": why, "source": idx.source, "data_time": idx.source_time or idx.fetched_at,
            "status_label": idx.status_label,
        }

    def build_tomorrow_watchlist(self, candidates_df: pd.DataFrame, market_info: dict,
                                 total_equity: float = 10000.0, avail_cash: float = 10000.0) -> tuple[pd.DataFrame, str]:
        """严格筛选 3~5 只观察名单；不足不凑数；不适合操作或无合格股票时返回空仓提示。"""
        if not market_info.get("market_ok"):
            return pd.DataFrame(), "行情异常，今日停止输出观察名单"
        if not market_info.get("allow_trade"):
            return pd.DataFrame(), "今日空仓观察（大盘环境不适合操作，严格控制回撤）"
        if candidates_df is None or candidates_df.empty:
            return pd.DataFrame(), "今日空仓观察（暂无最新选股扫描结果）"

        min_score = 72.0 if market_info.get("advice") == "谨慎操作" else float(get_settings().get("strategy", "min_score", 60))
        pool = candidates_df[(candidates_df["signal"] == 1) & (candidates_df["score"] >= min_score)].copy()
        if pool.empty:
            return pd.DataFrame(), f"今日空仓观察（无评分 ≥ {min_score:.0f} 的高胜率达标股，不凑数）"

        pool = pool.sort_values("score", ascending=False).head(5).reset_index(drop=True)
        rows = []
        for _, r in pool.iterrows():
            st = evaluate_pre_buy_state(
                ref_close=float(r["close"]), current_price=float(r["close"]), prev_close=float(r["close"]),
                code=str(r["code"]), name=str(r["name"]),
                entry_low=float(r["entry_low"]), entry_high=float(r["entry_high"]),
                stop_loss=float(r["stop_loss"]), take_profit=float(r["take_profit"]),
                market_allow=market_info["allow_trade"], data_usable=True,
                data_status=market_info.get("status_label", "延迟"),
                total_equity=total_equity, avail_cash=avail_cash,
                reasons=str(r.get("reasons", "")),
            )
            rows.append({
                "code": str(r["code"]).zfill(6),
                "name": str(r["name"]),
                "score": float(r["score"]),
                "price": float(r["close"]),
                "entry_zone": st["entry_zone"],
                "stop_loss": st["stop_loss"],
                "take_profit": st["take_profit"],
                "state": f"{st['state_code']}:{st['state_label']}",
                "conclusion": st["conclusion"],
                "qty": st["qty"],
                "reward_risk": st["reward_risk"],
                "reasons": str(r.get("reasons", "")),
                "no_buy_reason": st["no_buy_reason"],
            })
        out = pd.DataFrame(rows)
        msg = f"今日精选 {len(out)} 只（目标 3~5 只，门槛 ≥ {min_score:.0f} 分）"
        return out, msg

    def log_alert(self, code: str, name: str, category: str, state_from: str, state_to: str,
                  plan: dict, data_source: str, data_time: str, data_status: str) -> None:
        self.db.execute(
            "INSERT INTO autopilot_alerts(ts,code,name,category,state_from,state_to,conclusion,price_ref,"
            "reason,trigger_cond,reverse_cond,risk_hint,next_step,data_source,data_time,data_status) "
            "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                now_str(), code, name, category, state_from, state_to,
                plan.get("conclusion", ""), float(plan.get("price_ref") or 0),
                plan.get("reason", ""), plan.get("trigger_cond", ""), plan.get("reverse_cond", ""),
                plan.get("risk_hint", ""), plan.get("next_step", ""),
                data_source, data_time, data_status,
            ),
        )
