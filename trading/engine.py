"""自动模拟交易引擎（V2.0，纯模拟，严禁连接任何真实券商）。

核心保障：
- 资金账本（可用、冻结、市值、总资产、浮动盈亏、已实现盈亏）全量持久化至 SQLite。
- 严格遵循 A 股 T+1、涨跌停、100 股整数倍、交易时段、佣金/印花税/过户费/滑点。
- 禁止同一只股票重复持仓。
- 重启软件后完整恢复账户、冻结资金、挂单与持仓。
"""
from __future__ import annotations

import json
from datetime import datetime

import pandas as pd

from config.settings import get_settings
from core.logger import get_logger
from core.market_rules import in_trading_session, is_limit_down, is_limit_up, round_price
from data.repository import MarketRepository
from database.db import Database, now_str
from risk.manager import RiskManager

log = get_logger("trading.engine")


class PaperTradingEngine:
    def __init__(self, repo: MarketRepository, db: Database):
        self.repo = repo
        self.db = db
        self.ensure_account()

    # ------------------------------------------------------------------ 账户初始化与查询
    def ensure_account(self) -> dict:
        row = self.db.query_one("SELECT * FROM account WHERE id=1")
        if row:
            return row
        cap = float(get_settings().get("account", "initial_capital", 10000.0))
        ts = now_str()
        with self.db.transaction() as c:
            c.execute(
                "INSERT INTO account(id,initial_capital,cash,frozen,created_at,updated_at) VALUES(1,?,?,?,?,?)",
                (cap, cap, 0.0, ts, ts),
            )
            c.execute(
                "INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) "
                "VALUES(?,?,?,?,?,?,?,?)",
                (ts, cap, 0.0, cap, 0.0, "init", 1, "初始化模拟账户"),
            )
        return self.db.query_one("SELECT * FROM account WHERE id=1")

    def reset_account(self, initial_capital: float | None = None) -> dict:
        """重置模拟账户并备份原数据库。"""
        self.db.backup("before_reset")
        cap = float(initial_capital or get_settings().get("account", "initial_capital", 10000.0))
        ts = now_str()
        with self.db.transaction() as c:
            c.execute("DELETE FROM positions")
            c.execute("DELETE FROM orders")
            c.execute("DELETE FROM trades")
            c.execute("DELETE FROM cash_ledger")
            c.execute("DELETE FROM equity_curve")
            c.execute("DELETE FROM account WHERE id=1")
            c.execute(
                "INSERT INTO account(id,initial_capital,cash,frozen,created_at,updated_at) VALUES(1,?,?,?,?,?)",
                (cap, cap, 0.0, ts, ts),
            )
            c.execute(
                "INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) "
                "VALUES(?,?,?,?,?,?,?,?)",
                (ts, cap, 0.0, cap, 0.0, "init", 1, "重置模拟账户"),
            )
        self.db.log_event(f"模拟账户已重置，初始资金 {cap:.2f} 元")
        return self.account_summary()

    def account_summary(self) -> dict:
        acc = self.ensure_account()
        pos_list = self.db.query("SELECT * FROM positions ORDER BY buy_date, code")
        mv = sum(float(p["qty"]) * float(p["last_price"] or p["buy_price"]) for p in pos_list)
        cost_tot = sum(float(p["qty"]) * float(p["cost_price"]) for p in pos_list)
        floating_pnl = round(mv - cost_tot, 2)

        realized_row = self.db.query_one("SELECT COALESCE(SUM(pnl), 0) AS r FROM trades WHERE status='closed'")
        realized_pnl = round(float(realized_row["r"] or 0.0), 2)

        cash = round(float(acc["cash"]), 2)
        frozen = round(float(acc["frozen"]), 2)
        total = round(cash + frozen + mv, 2)
        init_cap = float(acc["initial_capital"])
        cum_ret = round((total / init_cap - 1) * 100, 2) if init_cap > 0 else 0.0

        peak_row = self.db.query_one("SELECT COALESCE(MAX(total), ?) AS p FROM equity_curve", (init_cap,))
        peak = max(float(peak_row["p"] or init_cap), total)
        cur_dd = round((peak - total) / peak * 100, 2) if peak > 0 else 0.0
        max_dd_row = self.db.query_one("SELECT COALESCE(MAX(drawdown), 0) AS m FROM equity_curve")
        max_dd = round(max(float(max_dd_row["m"] or 0.0), cur_dd), 2)

        stats = self.trade_stats()
        return {
            "initial_capital": init_cap,
            "cash": cash,
            "frozen": frozen,
            "market_value": round(mv, 2),
            "total": total,
            "floating_pnl": floating_pnl,
            "realized_pnl": realized_pnl,
            "cum_return": cum_ret,
            "drawdown": cur_dd,
            "max_drawdown": max_dd,
            "position_count": len(pos_list),
            **stats,
        }

    def trade_stats(self) -> dict:
        closed = self.db.query("SELECT pnl FROM trades WHERE status='closed'")
        n = len(closed)
        if n == 0:
            return {"trade_count": 0, "win_rate": 0.0, "profit_factor": 0.0}
        wins = [float(t["pnl"]) for t in closed if float(t["pnl"] or 0) > 0]
        losses = [float(t["pnl"]) for t in closed if float(t["pnl"] or 0) <= 0]
        win_rate = round(len(wins) / n * 100, 2)
        gw = sum(wins)
        gl = abs(sum(losses))
        pf = round(gw / gl, 2) if gl > 0 else (99.0 if gw > 0 else 0.0)
        return {"trade_count": n, "win_rate": win_rate, "profit_factor": pf}

    # ------------------------------------------------------------------ T+1 日切
    def roll_trading_day(self, trade_date: str) -> None:
        """进入新交易日时，解锁此前买入持仓的可卖数量（T+1），并清理过期未成交挂单。"""
        last_rolled = self.db.get_kv("last_rolled_date")
        if last_rolled == trade_date:
            return
        with self.db.transaction() as c:
            pos_rows = c.execute("SELECT code, qty, buy_date FROM positions").fetchall()
            for p in pos_rows:
                if p["buy_date"] < trade_date:
                    hd = self.repo.trading_days_between(p["buy_date"], trade_date)
                    c.execute("UPDATE positions SET avail_qty=?, hold_days=? WHERE code=?",
                              (p["qty"], hd, p["code"]))
            # 撤销旧交易日遗留的未成交挂单并解冻资金
            stale_orders = c.execute(
                "SELECT id, side, frozen_amount, code FROM orders WHERE status='pending' AND trade_date < ?",
                (trade_date,),
            ).fetchall()
            ts = now_str()
            for od in stale_orders:
                c.execute("UPDATE orders SET status='cancelled', updated_at=?, note='跨日自动撤单' WHERE id=?",
                          (ts, od["id"]))
                if od["side"] == "buy" and (od["frozen_amount"] or 0) > 0:
                    self._unfreeze_in_tx(c, float(od["frozen_amount"]), od["id"], f"跨日撤单解冻 {od['code']}")
        self.db.set_kv("last_rolled_date", trade_date)

    # ------------------------------------------------------------------ 资金冻结/解冻（事务内）
    def _freeze_in_tx(self, c, amount: float, ref_id: int, note: str) -> None:
        acc = c.execute("SELECT cash, frozen FROM account WHERE id=1").fetchone()
        new_cash = round(float(acc["cash"]) - amount, 2)
        new_frozen = round(float(acc["frozen"]) + amount, 2)
        ts = now_str()
        c.execute("UPDATE account SET cash=?, frozen=?, updated_at=? WHERE id=1", (new_cash, new_frozen, ts))
        c.execute(
            "INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) "
            "VALUES(?,?,?,?,?,?,?,?)",
            (ts, -amount, amount, new_cash, new_frozen, "freeze", ref_id, note),
        )

    def _unfreeze_in_tx(self, c, amount: float, ref_id: int, note: str) -> None:
        acc = c.execute("SELECT cash, frozen FROM account WHERE id=1").fetchone()
        new_cash = round(float(acc["cash"]) + amount, 2)
        new_frozen = round(max(0.0, float(acc["frozen"]) - amount), 2)
        ts = now_str()
        c.execute("UPDATE account SET cash=?, frozen=?, updated_at=? WHERE id=1", (new_cash, new_frozen, ts))
        c.execute(
            "INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) "
            "VALUES(?,?,?,?,?,?,?,?)",
            (ts, amount, -amount, new_cash, new_frozen, "unfreeze", ref_id, note),
        )

    # ------------------------------------------------------------------ 下单与成交
    def submit_buy(
        self,
        code: str,
        name: str,
        ref_price: float,
        stop_loss: float,
        take_profit: float,
        reason: str = "",
        trade_date: str | None = None,
        execute_now_price: float | None = None,
        prev_close: float | None = None,
    ) -> tuple[bool, str]:
        """提交模拟买入委托；若提供 execute_now_price 则立即按该价格撮合。"""
        code = str(code).zfill(6)
        trade_date = trade_date or datetime.now().strftime("%Y-%m-%d")
        self.roll_trading_day(trade_date)

        s = get_settings()
        risk = RiskManager(s.get("account"), s.get("fees"))
        summary = self.account_summary()

        pos_map = {p["code"]: p for p in self.db.query("SELECT * FROM positions")}
        pending_buys = {r["code"] for r in self.db.query("SELECT code FROM orders WHERE status='pending' AND side='buy'")}
        day_pnl = self._today_pnl(trade_date, summary["total"])
        consec_losses = self._consecutive_losses()

        ok, msg = risk.can_open_position(
            code, pos_map, pending_buys, summary["total"], day_pnl, summary["drawdown"],
            consecutive_losses=consec_losses,
        )
        if not ok:
            return False, msg

        est_price = risk.buy_exec_price(execute_now_price or ref_price)
        qty = risk.calc_position_size(summary["total"], summary["cash"], est_price, stop_loss)
        if qty < 100:
            return False, f"按2%风险及可用资金计算可买不足100股 (价格 {est_price:.2f} 元)"

        amt = round(est_price * qty, 2)
        fee = risk.calc_buy_fee(amt)
        freeze_amt = round(amt + fee, 2)
        if freeze_amt > summary["cash"]:
            return False, f"可用资金不足 (需 {freeze_amt:.2f}，可用 {summary['cash']:.2f})"

        ts = now_str()
        with self.db.transaction() as c:
            cur = c.execute(
                "INSERT INTO orders(created_at,trade_date,code,name,side,limit_price,qty,frozen_amount,"
                "stop_loss,take_profit,status,reason,plan,updated_at,note) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (ts, trade_date, code, name, "buy", ref_price, qty, freeze_amt, stop_loss, take_profit,
                 "pending", reason, json.dumps({"stop_loss": stop_loss, "take_profit": take_profit}), ts, ""),
            )
            order_id = cur.lastrowid
            self._freeze_in_tx(c, freeze_amt, order_id, f"买入委托冻结 {code} {qty}股")

        if execute_now_price is not None:
            filled, fmsg = self._fill_buy_order(order_id, execute_now_price, prev_close=prev_close, trade_date=trade_date)
            if not filled:
                self.cancel_order(order_id, fmsg)
                return False, fmsg
            return True, f"买入成交 {code} {name} {qty}股 @ {fmsg}"

        return True, f"已提交模拟买单 {code} {name} {qty}股（冻结 {freeze_amt:.2f} 元）"

    def _fill_buy_order(self, order_id: int, market_price: float, prev_close: float | None = None,
                        trade_date: str | None = None) -> tuple[bool, str]:
        od = self.db.query_one("SELECT * FROM orders WHERE id=? AND status='pending'", (order_id,))
        if not od:
            return False, "委托不存在或已处理"
        code = od["code"]
        name = od["name"]
        if prev_close and is_limit_up(market_price, prev_close, code, name):
            return False, f"{code} 涨停无法买入"
        if od["limit_price"] and market_price > float(od["limit_price"]) * 1.03:
            return False, f"{code} 现价 {market_price:.2f} 高于委托上限"

        s = get_settings()
        risk = RiskManager(s.get("account"), s.get("fees"))
        exec_p = risk.buy_exec_price(market_price)
        slip_cost = round((exec_p - market_price) * od["qty"], 2)
        amt = round(exec_p * od["qty"], 2)
        fee = risk.calc_buy_fee(amt)
        actual_cost = round(amt + fee, 2)
        frozen_amt = float(od["frozen_amount"])

        if actual_cost > frozen_amt + float(self.ensure_account()["cash"]):
            return False, "成交金额超出可用+冻结资金"

        ts = now_str()
        tdate = trade_date or od["trade_date"]
        max_hold = int(s.get("account", "max_hold_days", 5))
        cost_per_share = round(actual_cost / od["qty"], 4)

        with self.db.transaction() as c:
            # 二次检查防并发重复持仓
            dup = c.execute("SELECT code FROM positions WHERE code=?", (code,)).fetchone()
            if dup:
                return False, f"已存在 {code} 持仓"
            acc = c.execute("SELECT cash, frozen FROM account WHERE id=1").fetchone()
            diff = round(frozen_amt - actual_cost, 2)
            new_cash = round(float(acc["cash"]) + diff, 2)
            new_frozen = round(max(0.0, float(acc["frozen"]) - frozen_amt), 2)
            c.execute("UPDATE account SET cash=?, frozen=?, updated_at=? WHERE id=1", (new_cash, new_frozen, ts))
            c.execute(
                "INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) "
                "VALUES(?,?,?,?,?,?,?,?)",
                (ts, diff, -frozen_amt, new_cash, new_frozen, "buy", order_id, f"买入成交 {code} {od['qty']}股@{exec_p}"),
            )
            c.execute("UPDATE orders SET status='filled', updated_at=?, note=? WHERE id=?",
                      (ts, f"成交@{exec_p}", order_id))
            tcur = c.execute(
                "INSERT INTO trades(code,name,status,buy_time,buy_date,buy_price,qty,buy_fee,buy_slippage,"
                "stop_loss,take_profit,init_stop,buy_reason,order_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (code, name, "open", ts, tdate, exec_p, od["qty"], fee, slip_cost,
                 od["stop_loss"], od["take_profit"], od["stop_loss"], od["reason"], order_id),
            )
            trade_id = tcur.lastrowid
            c.execute(
                "INSERT INTO positions(code,name,trade_id,qty,avail_qty,cost_price,buy_price,buy_date,"
                "stop_loss,take_profit,max_hold_days,last_price,prev_close,last_update,hold_days) "
                "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,0)",
                (code, name, trade_id, od["qty"], 0, cost_per_share, exec_p, tdate,
                 od["stop_loss"], od["take_profit"], max_hold, market_price, prev_close or market_price, ts),
            )
        self.db.log_event(f"模拟买入成交: {code} {name} {od['qty']}股 @ {exec_p:.2f} (手续费 {fee:.2f})")
        return True, f"{exec_p:.2f}"

    def submit_sell(
        self,
        code: str,
        market_price: float,
        reason: str = "手动平仓",
        prev_close: float | None = None,
        trade_date: str | None = None,
    ) -> tuple[bool, str]:
        """立即按模拟市价卖出持仓（严格检查 T+1 与跌停）。"""
        code = str(code).zfill(6)
        trade_date = trade_date or datetime.now().strftime("%Y-%m-%d")
        self.roll_trading_day(trade_date)

        pos = self.db.query_one("SELECT * FROM positions WHERE code=?", (code,))
        if not pos:
            return False, f"无 {code} 持仓"
        if pos["buy_date"] >= trade_date or int(pos["avail_qty"]) <= 0:
            return False, f"A股 T+1 限制：{code} 为 {pos['buy_date']} 当日买入，今日不可卖出"
        if prev_close and is_limit_down(market_price, prev_close, code, pos["name"]):
            return False, f"{code} 跌停无法卖出"

        s = get_settings()
        risk = RiskManager(s.get("account"), s.get("fees"))
        exec_p = risk.sell_exec_price(market_price)
        qty = int(pos["avail_qty"])
        gross = round(exec_p * qty, 2)
        fee, tax = risk.calc_sell_costs(gross)
        slip_cost = round((market_price - exec_p) * qty, 2)
        net = round(gross - fee - tax, 2)

        buy_cost = float(pos["cost_price"]) * qty
        pnl = round(net - buy_cost, 2)
        pnl_pct = round(pnl / buy_cost * 100, 2) if buy_cost > 0 else 0.0
        ts = now_str()

        with self.db.transaction() as c:
            acc = c.execute("SELECT cash, frozen FROM account WHERE id=1").fetchone()
            new_cash = round(float(acc["cash"]) + net, 2)
            c.execute("UPDATE account SET cash=?, updated_at=? WHERE id=1", (new_cash, ts))
            c.execute(
                "INSERT INTO cash_ledger(ts,change,frozen_change,cash_after,frozen_after,ref_type,ref_id,note) "
                "VALUES(?,?,?,?,?,?,?,?)",
                (ts, net, 0.0, new_cash, float(acc["frozen"]), "sell", pos["trade_id"],
                 f"卖出成交 {code} {qty}股@{exec_p} ({reason})"),
            )
            c.execute(
                "UPDATE trades SET status='closed', sell_time=?, sell_date=?, sell_price=?, "
                "sell_fee=?, sell_tax=?, sell_slippage=?, pnl=?, pnl_pct=?, sell_reason=? WHERE id=?",
                (ts, trade_date, exec_p, fee, tax, slip_cost, pnl, pnl_pct, reason, pos["trade_id"]),
            )
            c.execute("DELETE FROM positions WHERE code=?", (code,))

        self.db.log_event(f"模拟卖出成交: {code} {pos['name']} {qty}股 @ {exec_p:.2f} 盈亏 {pnl:+.2f} ({reason})")
        return True, f"卖出成交 {code} @ {exec_p:.2f}，盈亏 {pnl:+.2f} 元 ({pnl_pct:+.2f}%)"

    def cancel_order(self, order_id: int, reason: str = "手动撤单") -> tuple[bool, str]:
        od = self.db.query_one("SELECT * FROM orders WHERE id=? AND status='pending'", (order_id,))
        if not od:
            return False, "委托不存在或已不可撤"
        ts = now_str()
        with self.db.transaction() as c:
            c.execute("UPDATE orders SET status='cancelled', updated_at=?, note=? WHERE id=?", (ts, reason, order_id))
            if od["side"] == "buy" and (od["frozen_amount"] or 0) > 0:
                self._unfreeze_in_tx(c, float(od["frozen_amount"]), order_id, f"{reason} 解冻 {od['code']}")
        return True, f"已撤单 {od['code']}"

    # ------------------------------------------------------------------ 盘中自动巡检与盯市
    def mark_to_market(self, quotes: pd.DataFrame, trade_date: str | None = None) -> list[str]:
        """更新持仓最新价，检查止损/止盈/保本移动/到期平仓，撮合待成交买单。返回事件列表。"""
        trade_date = trade_date or datetime.now().strftime("%Y-%m-%d")
        self.roll_trading_day(trade_date)
        events: list[str] = []
        if quotes is None or quotes.empty:
            return events

        qmap = quotes.set_index("code").to_dict("index")
        s = get_settings()
        be_r = float(s.get("strategy", "breakeven_after_r", 1.0))
        max_hold = int(s.get("account", "max_hold_days", 5))
        eod_exit_str = str(s.get("auto_trade", "eod_exit_time", "14:50"))
        now_t = datetime.now().strftime("%H:%M")

        # 1. 更新持仓现价并检查卖出条件
        for pos in self.db.query("SELECT * FROM positions"):
            code = pos["code"]
            q = qmap.get(code)
            if not q:
                continue
            price = float(q["price"])
            prev_c = float(q.get("prev_close") or pos["prev_close"] or price)
            self.db.execute("UPDATE positions SET last_price=?, prev_close=?, last_update=? WHERE code=?",
                            (price, prev_c, now_str(), code))

            # T+1 保护
            if pos["buy_date"] >= trade_date or int(pos["avail_qty"]) <= 0:
                continue

            # 移动止损：浮盈达 1R 后上移至成本价
            r_dist = float(pos["buy_price"]) - float(pos["stop_loss"] or pos["buy_price"])
            if r_dist > 0 and price >= float(pos["buy_price"]) + be_r * r_dist:
                new_sl = max(float(pos["stop_loss"]), round_price(float(pos["cost_price"]) * 1.003))
                if new_sl > float(pos["stop_loss"]):
                    self.db.execute("UPDATE positions SET stop_loss=? WHERE code=?", (new_sl, code))
                    pos["stop_loss"] = new_sl

            sell_reason = ""
            if pos["stop_loss"] and price <= float(pos["stop_loss"]):
                sell_reason = "触发止损"
            elif pos["take_profit"] and price >= float(pos["take_profit"]):
                sell_reason = "达到止盈目标"
            elif int(pos["hold_days"]) >= max_hold and now_t >= eod_exit_str:
                sell_reason = f"持仓满{max_hold}日尾盘平仓"

            if sell_reason:
                ok, msg = self.submit_sell(code, price, reason=sell_reason, prev_close=prev_c, trade_date=trade_date)
                events.append(msg if ok else f"卖出失败 {code}: {msg}")

        # 2. 撮合待成交买单
        for od in self.db.query("SELECT * FROM orders WHERE status='pending' AND side='buy'"):
            q = qmap.get(od["code"])
            if not q:
                continue
            price = float(q["price"])
            prev_c = float(q.get("prev_close") or price)
            ok, msg = self._fill_buy_order(od["id"], price, prev_close=prev_c, trade_date=trade_date)
            if ok:
                events.append(f"挂单成交 {od['code']} @ {msg}")

        self.record_equity_snapshot(trade_date)
        return events

    def run_auto_cycle(self, candidates_df: pd.DataFrame | None = None, ignore_session: bool = False) -> list[str]:
        """自动模拟交易主循环：检查交易时段 -> 刷新行情 -> 盯市止盈止损 -> 按候选信号买入。"""
        now = datetime.now()
        trade_date = now.strftime("%Y-%m-%d")
        if not ignore_session:
            if not self.repo.is_trading_day(trade_date) or not in_trading_session(now):
                return ["当前非A股交易时段，跳过自动交易撮合"]

        usable, u_msg = self.repo.is_market_data_usable()
        if not usable:
            return [f"行情异常，禁止自动模拟买卖: {u_msg}"]

        spot_res = self.repo.spot(ttl=10)
        if not spot_res.ok or spot_res.empty:
            return [f"行情获取失败: {spot_res.error}"]

        events = self.mark_to_market(spot_res.df, trade_date=trade_date)

        # 若传入候选股，自动择优买入信号股
        if candidates_df is not None and not candidates_df.empty:
            qmap = spot_res.df.set_index("code").to_dict("index")
            sigs = candidates_df[candidates_df["signal"] == 1].sort_values("score", ascending=False)
            for _, row in sigs.iterrows():
                code = str(row["code"]).zfill(6)
                q = qmap.get(code)
                if not q:
                    continue
                price = float(q["price"])
                prev_c = float(q.get("prev_close") or price)
                entry_high = float(row.get("entry_high") or price * 1.02)
                if price > entry_high:
                    continue
                ok, msg = self.submit_buy(
                    code=code, name=str(row["name"]), ref_price=price,
                    stop_loss=float(row["stop_loss"]), take_profit=float(row["take_profit"]),
                    reason=f"自动信号(评分{row['score']}): {str(row.get('reasons', ''))[:80]}",
                    trade_date=trade_date, execute_now_price=price, prev_close=prev_c,
                )
                if ok:
                    events.append(msg)
        return events

    def record_equity_snapshot(self, trade_date: str | None = None) -> dict:
        trade_date = trade_date or datetime.now().strftime("%Y-%m-%d")
        s = self.account_summary()
        prev = self.db.query_one("SELECT total FROM equity_curve WHERE date < ? ORDER BY date DESC LIMIT 1", (trade_date,))
        prev_tot = float(prev["total"]) if prev else s["initial_capital"]
        day_pnl = round(s["total"] - prev_tot, 2)
        self.db.execute(
            "INSERT OR REPLACE INTO equity_curve(date,cash,frozen,market_value,total,day_pnl,cum_return,drawdown,updated_at) "
            "VALUES(?,?,?,?,?,?,?,?,?)",
            (trade_date, s["cash"], s["frozen"], s["market_value"], s["total"], day_pnl,
             s["cum_return"], s["drawdown"], now_str()),
        )
        return s

    def _today_pnl(self, trade_date: str, current_total: float) -> float:
        prev = self.db.query_one("SELECT total FROM equity_curve WHERE date < ? ORDER BY date DESC LIMIT 1", (trade_date,))
        if not prev:
            return current_total - float(self.ensure_account()["initial_capital"])
        return current_total - float(prev["total"])

    def _consecutive_losses(self) -> int:
        rows = self.db.query("SELECT pnl FROM trades WHERE status='closed' ORDER BY id DESC LIMIT 10")
        cnt = 0
        for r in rows:
            if float(r["pnl"] or 0) <= 0:
                cnt += 1
            else:
                break
        return cnt
