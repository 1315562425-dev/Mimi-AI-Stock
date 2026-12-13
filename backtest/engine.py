"""历史数据回测引擎（V1.5）。

严格遵守：
1. 无未来函数：T 日收盘后仅用 <=T 日数据产生信号，T+1 日开盘价（含滑点）成交。
2. 遵循 A 股 T+1：T+1 日买入，最早 T+2 日卖出。
3. 考虑涨跌停、100 股整数倍、佣金、印花税、过户费与滑点。
4. 资金曲线与每一笔成交记录均可追溯并持久化到数据库。
"""
from __future__ import annotations

from datetime import datetime, timedelta
import json
from dataclasses import dataclass
from typing import Callable

import numpy as np
import pandas as pd

from config.settings import get_settings
from core.market_rules import is_limit_down, is_limit_up, round_price
from data.repository import MarketRepository
from database.db import Database, now_str
from risk.manager import RiskManager
from strategies.indicators import add_indicators
from strategies.screener import build_trade_plan, score_latest_bar


@dataclass
class BacktestResult:
    run_id: int
    metrics: dict
    equity_df: pd.DataFrame
    trades_df: pd.DataFrame


def _strategy_signal(row: pd.Series, strategy_key: str, st_cfg: dict) -> tuple[float, bool]:
    """三套独立对比策略（均仅使用当日及以前指标，严禁未来函数）：
    A: 原版综合评分
    B: 高胜率精选（多头排列 + 温和放量 + 严控追高 + 更高门槛）
    C: 板块龙头回踩（前期强势 + 缩量回踩均线企稳）
    """
    sc, has_sig, _ = score_latest_bar(row, cfg_strategy=st_cfg)
    if strategy_key == "A":
        return sc, has_sig

    close = float(row.get("close") or 0)
    open_p = float(row.get("open") or close)
    ma5 = row.get("ma5")
    ma10 = row.get("ma10")
    ma20 = row.get("ma20")
    ma20_slope = row.get("ma20_slope")
    vol_r = row.get("vol_ratio5")
    rsi14 = row.get("rsi14")
    ret5 = row.get("ret5")
    ret20 = row.get("ret20")

    if close <= 0 or pd.isna(ma20) or pd.isna(ma10) or pd.isna(ma5):
        return sc, False

    if strategy_key == "B":
        ok = (
            sc >= 66
            and close > ma5 > ma10 > ma20
            and (not pd.isna(ma20_slope) and ma20_slope > 0)
            and (not pd.isna(vol_r) and 1.15 <= vol_r <= 3.5)
            and (not pd.isna(rsi14) and 50 <= rsi14 <= 74)
            and (not pd.isna(ret5) and 0.0 <= ret5 <= 0.16)
        )
        return sc, ok

    if strategy_key == "C":
        # 龙头回踩：近20日有明显强趋势，近日缩量回踩MA10/MA5附近收阳企稳
        near_ma = (close >= ma10 * 0.985) and (close <= ma5 * 1.02)
        shrink_vol = pd.isna(vol_r) or vol_r <= 1.25
        ok = (
            sc >= 58
            and (not pd.isna(ret20) and ret20 >= 0.08)
            and close > ma20
            and near_ma
            and shrink_vol
            and close >= open_p
        )
        return sc, ok

    return sc, has_sig


class BacktestEngine:
    def __init__(self, repo: MarketRepository, db: Database):
        self.repo = repo
        self.db = db

    def run(
        self,
        codes: list[str],
        names: dict[str, str] | None = None,
        start_date: str = "",
        end_date: str = "",
        initial_capital: float | None = None,
        strategy_key: str = "A",
        progress: Callable[[int, int, str], None] | None = None,
    ) -> BacktestResult:
        s = get_settings()
        acc_cfg = s.get("account")
        st_cfg = s.get("strategy")
        risk = RiskManager(acc_cfg, s.get("fees"))

        cap = float(initial_capital or acc_cfg.get("initial_capital", 10000.0))
        max_hold = int(acc_cfg.get("max_hold_days", 5))
        be_r = float(st_cfg.get("breakeven_after_r", 1.0))
        names = names or {}

        # 默认最近一年自然交易日区间
        if not end_date:
            end_date = datetime.now().strftime("%Y-%m-%d")
        if not start_date:
            start_date = (datetime.strptime(end_date, "%Y-%m-%d") - timedelta(days=365)).strftime("%Y-%m-%d")
        # 多拉取 60 天前置数据用于计算 MA60/ATR 等指标，避免开头丢数据
        fetch_start = (datetime.strptime(start_date, "%Y-%m-%d") - timedelta(days=90)).strftime("%Y-%m-%d")

        # 1. 加载各股票历史日线并计算指标（纯因果）
        bars_by_code: dict[str, pd.DataFrame] = {}
        all_dates: set[str] = set()
        total_codes = len(codes)
        for i, code in enumerate(codes):
            code = str(code).zfill(6)
            if progress:
                progress(i + 1, total_codes, f"加载回测数据 {code} ({i + 1}/{total_codes})")
            df = self.repo.get_hist(code, days=400, start=fetch_start, end=end_date)
            if df.empty or len(df) < 30:
                continue
            ind = add_indicators(df)
            ind["prev_close"] = ind["close"].shift(1)
            bars_by_code[code] = ind.set_index("date", drop=False)
            all_dates.update(ind["date"].tolist())

        dates = sorted(all_dates)
        if start_date:
            dates = [d for d in dates if d >= start_date]
        if end_date:
            dates = [d for d in dates if d <= end_date]
        if len(dates) < 5:
            raise ValueError("有效回测交易日不足，请检查股票池或日期范围")

        # 2. 按交易日逐日撮合
        cash = cap
        positions: dict[str, dict] = {}
        pending_signals: list[dict] = []
        closed_trades: list[dict] = []
        equity_rows: list[dict] = []
        peak_equity = cap

        for idx_d, d in enumerate(dates):
            day_open_equity = cash + sum(
                pos["qty"] * (bars_by_code[c].loc[d, "open"] if d in bars_by_code[c].index else pos["last_price"])
                for c, pos in positions.items()
            )
            day_start_total = equity_rows[-1]["total"] if equity_rows else cap

            # A. 先处理 T+1 持仓卖出检查（开盘/盘中触发止损止盈，或到期尾盘卖出）
            for c in list(positions.keys()):
                pos = positions[c]
                bdf = bars_by_code[c]
                if d not in bdf.index:
                    continue
                bar = bdf.loc[d]
                if float(bar.get("volume") or 0) <= 0:
                    continue  # 停牌日跳过，不计入持仓天数也不撮合
                pos["last_price"] = float(bar["close"])
                pos["hold_days"] += 1
                prev_c = float(bar["prev_close"]) if not pd.isna(bar["prev_close"]) else pos["buy_price"]

                # T+1：买入当天不在此循环，第二天起才可卖
                one_word_down = is_limit_down(float(bar["high"]), prev_c, c, names.get(c))
                if one_word_down:
                    continue  # 一字跌停无法卖出

                exit_price = None
                exit_reason = ""
                op = float(bar["open"])
                hi = float(bar["high"])
                lo = float(bar["low"])
                cl = float(bar["close"])

                if op <= pos["stop_loss"]:
                    exit_price = op
                    exit_reason = "跳空止损"
                elif lo <= pos["stop_loss"]:
                    exit_price = pos["stop_loss"]
                    exit_reason = "触及止损"
                elif hi >= pos["take_profit"]:
                    exit_price = max(op, pos["take_profit"])
                    exit_reason = "达到止盈目标"
                elif pos["hold_days"] >= max_hold:
                    exit_price = cl
                    exit_reason = f"持仓满{max_hold}日到期平仓"

                # 浮盈达 1R 后止损上移保本（仅影响次日）
                if exit_price is None:
                    r_dist = pos["buy_price"] - pos["init_stop"]
                    if r_dist > 0 and hi >= pos["buy_price"] + be_r * r_dist:
                        pos["stop_loss"] = max(pos["stop_loss"], round_price(pos["buy_price"] * 1.003))

                if exit_price is not None:
                    exec_p = risk.sell_exec_price(exit_price)
                    gross = exec_p * pos["qty"]
                    fee, tax = risk.calc_sell_costs(gross)
                    net = gross - fee - tax
                    cash += net
                    pnl = net - pos["buy_cost"]
                    pnl_pct = pnl / pos["buy_cost"] * 100
                    closed_trades.append({
                        "code": c, "name": names.get(c, c),
                        "signal_date": pos["signal_date"], "buy_date": pos["buy_date"],
                        "buy_price": pos["buy_price"], "qty": pos["qty"],
                        "stop_loss": pos["init_stop"], "take_profit": pos["take_profit"],
                        "sell_date": d, "sell_price": exec_p,
                        "hold_days": pos["hold_days"],
                        "fees": round(pos["buy_fee"] + fee + tax, 2),
                        "pnl": round(pnl, 2), "pnl_pct": round(pnl_pct, 2),
                        "exit_reason": exit_reason,
                    })
                    del positions[c]

            # B. 执行昨日收盘产生的买入信号（今日开盘价买入）
            pending_signals.sort(key=lambda x: x["score"], reverse=True)
            for sig in pending_signals:
                c = sig["code"]
                bdf = bars_by_code.get(c)
                if bdf is None or d not in bdf.index:
                    continue
                bar = bdf.loc[d]
                if float(bar.get("volume") or 0) <= 0:
                    continue  # 停牌日不可买入
                amt_bar = bar.get("amount")
                if amt_bar is not None and not pd.isna(amt_bar) and float(amt_bar) < 5e7:
                    continue  # 流动性不足不成交
                op = float(bar["open"])
                prev_c = float(bar["prev_close"]) if not pd.isna(bar["prev_close"]) else op
                if is_limit_up(op, prev_c, c, names.get(c)):
                    continue  # 一字/开盘涨停买不进
                if op > sig["plan"]["entry_high"] or op <= sig["plan"]["stop_loss"]:
                    continue  # 高开超出买入区间或低开破止损放弃
                cur_dd = max(0.0, (peak_equity - day_open_equity) / peak_equity * 100) if peak_equity > 0 else 0.0
                ok, _ = risk.can_open_position(c, positions, set(), day_open_equity, 0.0, cur_dd)
                if not ok:
                    continue
                exec_p = risk.buy_exec_price(op)
                qty = risk.calc_position_size(day_open_equity, cash, exec_p, sig["plan"]["stop_loss"])
                if qty < 100:
                    continue
                amt = exec_p * qty
                fee = risk.calc_buy_fee(amt)
                total_cost = amt + fee
                if total_cost > cash:
                    continue
                cash -= total_cost
                positions[c] = {
                    "qty": qty, "buy_price": exec_p, "buy_fee": fee, "buy_cost": total_cost,
                    "buy_date": d, "signal_date": sig["signal_date"],
                    "stop_loss": sig["plan"]["stop_loss"], "init_stop": sig["plan"]["stop_loss"],
                    "take_profit": sig["plan"]["take_profit"],
                    "last_price": float(bar["close"]), "hold_days": 0,
                }
            pending_signals = []

            # C. 收盘后扫描当日新信号（供明日开盘执行）
            if idx_d < len(dates) - 1:
                for c, bdf in bars_by_code.items():
                    if c in positions or d not in bdf.index:
                        continue
                    row = bdf.loc[d]
                    if float(row.get("volume") or 0) <= 0:
                        continue
                    sc, has_sig = _strategy_signal(row, strategy_key, st_cfg)
                    if has_sig:
                        plan = build_trade_plan(row, cfg_strategy=st_cfg)
                        pending_signals.append({"code": c, "score": sc, "signal_date": d, "plan": plan})

            # D. 记录当日净值
            mv = sum(pos["qty"] * pos["last_price"] for pos in positions.values())
            tot = round(cash + mv, 2)
            peak_equity = max(peak_equity, tot)
            dd = round((peak_equity - tot) / peak_equity * 100, 2) if peak_equity > 0 else 0.0
            equity_rows.append({
                "date": d, "cash": round(cash, 2), "market_value": round(mv, 2), "total": tot,
                "day_pnl": round(tot - day_start_total, 2),
                "cum_return": round((tot / cap - 1) * 100, 2),
                "drawdown": dd,
            })

        eq_df = pd.DataFrame(equity_rows)
        tr_df = pd.DataFrame(closed_trades)
        metrics = self._calc_metrics(cap, eq_df, tr_df)
        metrics["actual_start"] = dates[0]
        metrics["actual_end"] = dates[-1]
        metrics["trading_days"] = len(dates)
        metrics["valid_codes"] = len(bars_by_code)
        metrics["requested_codes"] = total_codes
        metrics["completeness_pct"] = round(len(bars_by_code) / max(1, total_codes) * 100, 1)
        metrics["strategy_key"] = strategy_key
        metrics["short_history_warning"] = (
            f"实际有效交易日 {len(dates)} 天（不足完整一年约242天）" if len(dates) < 200 else "完整覆盖近一年交易日"
        )
        params = {"strategy": strategy_key, "codes_count": len(bars_by_code), "start": dates[0], "end": dates[-1], "initial_capital": cap}

        cur = self.db.execute(
            "INSERT INTO backtest_runs(created_at,params,metrics,equity,note) VALUES(?,?,?,?,?)",
            (now_str(), json.dumps(params, ensure_ascii=False), json.dumps(metrics, ensure_ascii=False),
             eq_df.to_json(orient="records"), ""),
        )
        run_id = cur.lastrowid
        if not tr_df.empty:
            self.db.executemany(
                "INSERT INTO backtest_trades(run_id,code,name,signal_date,buy_date,buy_price,qty,stop_loss,take_profit,"
                "sell_date,sell_price,fees,pnl,pnl_pct,exit_reason) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                [(run_id, r.code, r.name, r.signal_date, r.buy_date, r.buy_price, r.qty, r.stop_loss, r.take_profit,
                  r.sell_date, r.sell_price, r.fees, r.pnl, r.pnl_pct, r.exit_reason) for r in tr_df.itertuples()],
            )
        return BacktestResult(run_id=run_id, metrics=metrics, equity_df=eq_df, trades_df=tr_df)

    @staticmethod
    def _calc_metrics(cap: float, eq_df: pd.DataFrame, tr_df: pd.DataFrame) -> dict:
        final_eq = float(eq_df["total"].iloc[-1])
        tot_ret = round((final_eq / cap - 1) * 100, 2)
        max_dd = float(eq_df["drawdown"].max()) if not eq_df.empty else 0.0
        n_trades = len(tr_df)
        if n_trades == 0:
            return {
                "initial_capital": cap, "final_equity": final_eq, "net_pnl": round(final_eq - cap, 2),
                "total_return": tot_ret, "max_drawdown": max_dd, "trade_count": 0, "win_rate": 0.0,
                "profit_factor": 0.0, "avg_win": 0.0, "avg_loss": 0.0, "avg_hold_days": 0.0,
                "max_consec_losses": 0, "expected_return_pct": 0.0,
            }
        wins = tr_df[tr_df["pnl"] > 0]
        losses = tr_df[tr_df["pnl"] <= 0]
        win_rate = round(len(wins) / n_trades * 100, 2)
        gross_win = float(wins["pnl"].sum()) if not wins.empty else 0.0
        gross_loss = abs(float(losses["pnl"].sum())) if not losses.empty else 0.0
        pf = round(gross_win / gross_loss, 2) if gross_loss > 0 else (99.0 if gross_win > 0 else 0.0)
        max_consec = 0
        cur_consec = 0
        for p in tr_df["pnl"]:
            if p <= 0:
                cur_consec += 1
                max_consec = max(max_consec, cur_consec)
            else:
                cur_consec = 0
        avg_hold = round(float(tr_df["hold_days"].mean()), 2) if "hold_days" in tr_df.columns else 0.0
        exp_ret = round(float(tr_df["pnl_pct"].mean()), 2)
        return {
            "initial_capital": cap,
            "final_equity": final_eq,
            "net_pnl": round(final_eq - cap, 2),
            "total_return": tot_ret,
            "max_drawdown": round(max_dd, 2),
            "trade_count": n_trades,
            "win_rate": win_rate,
            "profit_factor": pf,
            "avg_win": round(float(wins["pnl"].mean()), 2) if not wins.empty else 0.0,
            "avg_loss": round(float(losses["pnl"].mean()), 2) if not losses.empty else 0.0,
            "avg_hold_days": avg_hold,
            "max_consec_losses": max_consec,
            "expected_return_pct": exp_ret,
        }

    def compare_strategies(
        self,
        codes: list[str],
        names: dict[str, str] | None = None,
        start_date: str = "",
        end_date: str = "",
        initial_capital: float | None = None,
    ) -> dict:
        """在相同区间、股票池、交易成本与风控规则下公平对比 A/B/C 三套策略。"""
        labels = {"A": "A组:原版综合评分", "B": "B组:高胜率精选", "C": "C组:板块龙头回踩"}
        results = {}
        rows = []
        for k, lbl in labels.items():
            res = self.run(codes, names=names, start_date=start_date, end_date=end_date,
                           initial_capital=initial_capital, strategy_key=k)
            results[k] = res
            m = res.metrics
            rows.append({
                "strategy": lbl,
                "total_return": m["total_return"],
                "net_pnl": m["net_pnl"],
                "win_rate": m["win_rate"],
                "profit_factor": m["profit_factor"],
                "max_drawdown": m["max_drawdown"],
                "trade_count": m["trade_count"],
                "avg_hold_days": m["avg_hold_days"],
                "max_consec_losses": m["max_consec_losses"],
                "expected_return_pct": m["expected_return_pct"],
            })
        comp_df = pd.DataFrame(rows)
        best = comp_df.sort_values(["expected_return_pct", "win_rate"], ascending=[False, False]).iloc[0]
        summary = (
            f"三策略同池同成本对比结论：表现最佳为【{best['strategy']}】"
            f"（一年收益 {best['total_return']:+.2f}%，胜率 {best['win_rate']:.1f}%，"
            f"盈亏比 {best['profit_factor']:.2f}，最大回撤 {best['max_drawdown']:.2f}%）。"
            f"注：若样本交易次数少于20笔，统计稳定性有限，需结合样本外跟踪验证。"
        )
        return {"table": comp_df, "results": results, "summary": summary}
