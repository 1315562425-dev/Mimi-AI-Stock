"""个人持仓自动驾驶与「我的持仓顾问」（支持手动录入、文本/截图识别确认、全程7要素操作建议）。"""
from __future__ import annotations

import base64
import json
import re
from datetime import datetime
from pathlib import Path

import pandas as pd
import requests

from ai.engine import AIAnalyzer
from config.settings import get_settings
from core.market_rules import is_limit_down, is_limit_up, round_price
from data.repository import MarketRepository
from database.db import Database, now_str
from strategies.autopilot import AutopilotEngine
from strategies.indicators import add_indicators


class PositionAdvisor:
    def __init__(self, repo: MarketRepository, db: Database, ai: AIAnalyzer):
        self.repo = repo
        self.db = db
        self.ai = ai
        self.autopilot = AutopilotEngine(repo, db)

    # ------------------------------------------------------------------ 股票名称/代码解析
    def resolve_stock(self, code_or_name: str) -> tuple[str, str]:
        q = str(code_or_name).strip()
        names = self.repo.stock_names()
        if q.isdigit() and len(q) <= 6:
            c = q.zfill(6)
            return c, names.get(c, c)
        for c, n in names.items():
            if n == q or q in n:
                return c, n
        # 若股票列表暂未加载，尝试从历史持仓或信号表匹配
        row = self.db.query_one("SELECT code, name FROM signal_history WHERE code=? OR name LIKE ? LIMIT 1", (q.zfill(6), f"%{q}%"))
        if row:
            return row["code"], row["name"]
        return (q.zfill(6) if q.isdigit() else ""), q

    # ------------------------------------------------------------------ 持仓录入与识别
    def add_holding(
        self,
        code_or_name: str,
        buy_price: float,
        qty: int,
        buy_date: str | None = None,
        fees: float = 0.0,
        notes: str = "",
    ) -> tuple[bool, str, int | None]:
        code, name = self.resolve_stock(code_or_name)
        if not code or not code.isdigit() or len(code) != 6:
            return False, f"未能识别股票代码: {code_or_name}", None
        if buy_price <= 0 or qty <= 0:
            return False, "买入价格和数量必须大于 0", None

        buy_date = buy_date or datetime.now().strftime("%Y-%m-%d")
        cost_price = round((buy_price * qty + fees) / qty, 4)

        # 基于真实 ATR/日线计算止损止盈初始参考（无日线时按保守百分比）
        sl = round_price(cost_price * 0.95)
        tp1 = round_price(cost_price * 1.06)
        tp2 = round_price(cost_price * 1.12)
        hist = self.repo.get_hist(code, days=60)
        if not hist.empty and len(hist) >= 20:
            ind = add_indicators(hist)
            atr = ind["atr14"].iloc[-1]
            if not pd.isna(atr) and atr > 0:
                dist = max(cost_price * 0.03, min(cost_price * 0.07, float(atr) * 1.5))
                sl = round_price(cost_price - dist)
                tp1 = round_price(cost_price + dist * 1.5)
                tp2 = round_price(cost_price + dist * 2.5)

        ts = now_str()
        with self.db.transaction() as c:
            cur = c.execute(
                "INSERT INTO user_holdings(code,name,buy_price,qty,buy_date,cost_price,fees,strategy_name,"
                "stop_loss,take_profit1,take_profit2,trailing_stop,invalid_price,plan_days,status,notes,created_at,updated_at) "
                "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (code, name, buy_price, qty, buy_date, cost_price, fees, "短线精选(1~5日)",
                 sl, tp1, tp2, sl, sl, 5, "open", notes, ts, ts),
            )
            hid = cur.lastrowid
            c.execute(
                "INSERT INTO user_trade_actions(holding_id,ts,trade_date,code,name,action_type,price,qty,fees,reason) "
                "VALUES(?,?,?,?,?,?,?,?,?,?)",
                (hid, ts, buy_date, code, name, "buy", buy_price, qty, fees, notes or "用户确认买入建仓"),
            )
        return True, f"已录入持仓：{code} {name} {qty}股 @ 成本 {cost_price:.2f} 元（止损 {sl} / 止盈1 {tp1}）", hid

    def sync_existing_holdings_actions(self) -> None:
        """为升级前已录入的持仓补全初始建仓记录，不覆盖或删除任何已有数据。"""
        rows = self.db.query("SELECT * FROM user_holdings")
        for h in rows:
            exists = self.db.query_one("SELECT 1 FROM user_trade_actions WHERE holding_id=?", (h["id"],))
            if not exists:
                self.db.execute(
                    "INSERT INTO user_trade_actions(holding_id,ts,trade_date,code,name,action_type,price,qty,fees,reason) "
                    "VALUES(?,?,?,?,?,?,?,?,?,?)",
                    (h["id"], h.get("created_at") or now_str(), h["buy_date"], h["code"], h.get("name", ""),
                     "buy", h["buy_price"], h["qty"], h.get("fees") or 0.0, h.get("notes") or "历史持仓建档"),
                )

    def record_holding_action(
        self,
        holding_id: int,
        action_type: str,
        price: float,
        qty: int,
        trade_date: str | None = None,
        fees: float = 0.0,
        reason: str = "",
        advice_snapshot: str = "",
    ) -> tuple[bool, str]:
        """记录持仓后续操作（add/reduce/take_profit/stop_loss/sell）并关联持仓档案。"""
        h = self.db.query_one("SELECT * FROM user_holdings WHERE id=?", (holding_id,))
        if not h:
            return False, "未找到对应的持仓档案"
        if h["status"] != "open":
            return False, "该持仓档案已平仓"
        if price <= 0 or qty <= 0:
            return False, "操作价格和数量必须大于 0"

        trade_date = trade_date or datetime.now().strftime("%Y-%m-%d")
        ts = now_str()
        old_qty = int(h["qty"])
        old_cost = float(h["cost_price"])
        old_fees = float(h.get("fees") or 0.0)

        if action_type == "add":
            new_qty = old_qty + qty
            new_cost = round((old_cost * old_qty + price * qty + fees) / new_qty, 4)
            new_fees = round(old_fees + fees, 2)
            with self.db.transaction() as c:
                c.execute("UPDATE user_holdings SET qty=?, cost_price=?, fees=?, updated_at=? WHERE id=?",
                          (new_qty, new_cost, new_fees, ts, holding_id))
                c.execute(
                    "INSERT INTO user_trade_actions(holding_id,ts,trade_date,code,name,action_type,price,qty,fees,reason,advice_snapshot) "
                    "VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                    (holding_id, ts, trade_date, h["code"], h["name"], "add", price, qty, fees,
                     reason or "加仓", advice_snapshot),
                )
            return True, f"已记录加仓：{h['code']} {h['name']} +{qty}股 @ {price:.2f}（最新成本 {new_cost:.2f}）"

        if action_type in ("reduce", "take_profit", "stop_loss", "sell"):
            if qty > old_qty:
                return False, f"卖出数量 ({qty}) 不能大于当前持仓 ({old_qty})"
            rem_qty = old_qty - qty
            new_status = "closed" if rem_qty == 0 else "open"
            realized_pnl = round(price * qty - fees - old_cost * qty, 2)
            base_cost = old_cost * qty
            realized_pct = round(realized_pnl / base_cost * 100, 2) if base_cost > 0 else 0.0
            with self.db.transaction() as c:
                c.execute("UPDATE user_holdings SET qty=?, status=?, updated_at=? WHERE id=?",
                          (rem_qty, new_status, ts, holding_id))
                c.execute(
                    "INSERT INTO user_trade_actions(holding_id,ts,trade_date,code,name,action_type,price,qty,fees,"
                    "realized_pnl,realized_pnl_pct,reason,advice_snapshot) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (holding_id, ts, trade_date, h["code"], h["name"], action_type, price, qty, fees,
                     realized_pnl, realized_pct, reason or action_type, advice_snapshot),
                )
            return True, f"已记录 {action_type}：{h['code']} {h['name']} {qty}股 @ {price:.2f}，实现盈亏 {realized_pnl:+.2f} 元 ({realized_pct:+.2f}%)"

        return False, f"不支持的操作类型: {action_type}"

    def list_user_trade_actions(self, limit: int = 200) -> pd.DataFrame:
        self.sync_existing_holdings_actions()
        return self.db.query_df("SELECT * FROM user_trade_actions ORDER BY id DESC LIMIT ?", (limit,))

    def close_holding(self, holding_id: int) -> None:
        self.db.execute("UPDATE user_holdings SET status='closed', updated_at=? WHERE id=?", (now_str(), holding_id))

    def list_holdings(self, status: str = "open") -> list[dict]:
        return self.db.query("SELECT * FROM user_holdings WHERE status=? ORDER BY id DESC", (status,))

    def parse_holding_text(self, text: str) -> list[dict]:
        """从粘贴文本中提取持仓候选列表，返回供用户确认（不直接入库）。"""
        results = []
        names = self.repo.stock_names()
        rev_names = {n: c for c, n in names.items()}

        for line in text.strip().splitlines():
            line = line.strip()
            if not line:
                continue
            code = ""
            name = ""
            m_code = re.search(r"\b(\d{6})\b", line)
            if m_code:
                code = m_code.group(1)
                name = names.get(code, code)
            else:
                for n, c in rev_names.items():
                    if len(n) >= 2 and n in line:
                        code, name = c, n
                        break
            if not code:
                continue

            # 提取价格、数量、日期
            m_date = re.search(r"(20\d{2}[-/]\d{1,2}[-/]\d{1,2})", line)
            bdate = m_date.group(1).replace("/", "-") if m_date else datetime.now().strftime("%Y-%m-%d")

            # 移除代码和日期后提取数字
            clean = re.sub(r"20\d{2}[-/]\d{1,2}[-/]\d{1,2}", " ", line)
            clean = re.sub(r"\b" + code + r"\b", " ", clean)
            nums = [float(x) for x in re.findall(r"\d+(?:\.\d+)?", clean)]
            if len(nums) < 2:
                continue
            # 识别数量（>=100的整数或整百）与价格
            qty_candidates = [int(x) for x in nums if x >= 100 and float(x).is_integer()]
            price_candidates = [x for x in nums if 0.5 <= x <= 2000 and x not in qty_candidates]
            if not qty_candidates or not price_candidates:
                continue
            results.append({
                "code": code,
                "name": name,
                "buy_price": round(price_candidates[0], 3),
                "qty": qty_candidates[0],
                "buy_date": bdate,
            })
        return results

    def parse_holding_screenshot(self, image_path: str) -> tuple[bool, list[dict], str]:
        """识别持仓截图并返回待确认列表。仅在配置了支持视觉的模型时调用，绝不编造。"""
        p = Path(image_path)
        if not p.exists():
            return False, [], "图片文件不存在"
        cfg = get_settings().get("ai")
        prov = str(cfg.get("provider", "rule")).lower()
        if prov != "openai" or not cfg.get("api_key"):
            return False, [], "当前未配置支持视觉识别的云端大模型 API Key，请改用「粘贴持仓文本」或先在系统设置中配置支持图片的模型。"

        b64 = base64.b64encode(p.read_bytes()).decode("ascii")
        ext = p.suffix.lstrip(".").lower() or "png"
        url = f"{str(cfg.get('base_url', '')).rstrip('/')}/chat/completions"
        payload = {
            "model": cfg.get("model", "gpt-4o-mini"),
            "messages": [{
                "role": "user",
                "content": [
                    {"type": "text", "text": "请识别截图中的A股持仓，只输出JSON数组，每项包含 code(6位代码), name, buy_price(成本价), qty(持仓股数), buy_date(YYYY-MM-DD，未知留空)。无法识别则返回[]。"},
                    {"type": "image_url", "image_url": {"url": f"data:image/{ext};base64,{b64}"}},
                ],
            }],
            "temperature": 0.1,
        }
        try:
            r = requests.post(url, headers={"Authorization": f"Bearer {cfg.get('api_key')}"}, json=payload, timeout=45)
            r.raise_for_status()
            txt = r.json()["choices"][0]["message"]["content"]
            m = re.search(r"\[.*\]", txt, re.S)
            if not m:
                return False, [], "模型未返回有效JSON持仓列表"
            items = json.loads(m.group(0))
            cleaned = []
            for it in items:
                c, n = self.resolve_stock(str(it.get("code") or it.get("name") or ""))
                if c and it.get("buy_price") and it.get("qty"):
                    cleaned.append({
                        "code": c, "name": n,
                        "buy_price": float(it["buy_price"]), "qty": int(it["qty"]),
                        "buy_date": str(it.get("buy_date") or datetime.now().strftime("%Y-%m-%d")),
                    })
            return True, cleaned, f"识别到 {len(cleaned)} 条持仓，请核对后确认录入"
        except Exception as e:  # noqa: BLE001
            return False, [], f"截图识别失败({e})，建议改用文本粘贴录入"

    # ------------------------------------------------------------------ 持仓持续诊断（5 大问题 + 7 要素）
    def evaluate_holding(self, holding: dict) -> dict:
        code = str(holding["code"]).zfill(6)
        name = holding.get("name") or code
        cost = float(holding["cost_price"])
        qty = int(holding["qty"])
        buy_date = str(holding["buy_date"])
        sl = float(holding.get("stop_loss") or round_price(cost * 0.95))
        tp1 = float(holding.get("take_profit1") or round_price(cost * 1.06))
        tp2 = float(holding.get("take_profit2") or round_price(cost * 1.12))
        plan_days = int(holding.get("plan_days") or 5)

        hist = self.repo.get_hist(code, days=90)
        spot_res = self.repo.spot(ttl=20)
        mkt = self.autopilot.assess_today_market()

        # 获取当前最新有效价格
        cur_price = None
        prev_close = None
        data_source = ""
        data_time = ""
        data_status = "缺失"

        if spot_res.ok and not spot_res.empty:
            hit = spot_res.df[spot_res.df["code"] == code]
            if not hit.empty:
                cur_price = float(hit.iloc[0]["price"])
                prev_close = float(hit.iloc[0].get("prev_close") or cur_price)
                data_source = spot_res.source
                data_time = spot_res.source_time or spot_res.fetched_at
                data_status = spot_res.status_label
        if cur_price is None and not hist.empty:
            cur_price = float(hist["close"].iloc[-1])
            prev_close = float(hist["close"].iloc[-2]) if len(hist) >= 2 else cur_price
            data_source = str(hist["source"].iloc[-1]) if "source" in hist.columns else "cache"
            data_time = str(hist["date"].iloc[-1])
            data_status = "历史"

        if cur_price is None or hist.empty or len(hist) < 20:
            return {
                "code": code, "name": name, "cur_price": None,
                "pnl": None, "pnl_pct": None, "hold_days": 0,
                "conclusion": "暂时等待观察（行情或历史数据不足，无法判断）",
                "op_price": "--",
                "reason": "当前缺少足够的有效行情或20日K线数据，系统拒绝编造价格建议。",
                "trigger_cond": "等待行情接口恢复且补全历史日线",
                "reverse_cond": "数据恢复后自动重新诊断",
                "risk_hint": "数据不完整时盲目操作存在较大不确定性。",
                "next_step": "刷新行情或检查网络/数据源状态。",
                "tp1": tp1, "tp2": tp2, "sl": sl, "trailing": sl, "invalid_price": sl,
                "data_source": data_source or "--", "data_time": data_time or "--", "data_status": data_status,
            }

        ind = add_indicators(hist)
        last = ind.iloc[-1]
        ma5 = float(last["ma5"]) if not pd.isna(last.get("ma5")) else cur_price
        ma20 = float(last["ma20"])
        rsi14 = float(last["rsi14"]) if not pd.isna(last.get("rsi14")) else 50.0
        vol_r = float(last["vol_ratio5"]) if not pd.isna(last.get("vol_ratio5")) else 1.0

        pnl = round((cur_price - cost) * qty, 2)
        pnl_pct = round((cur_price / cost - 1) * 100, 2)
        hold_days = self.repo.trading_days_between(buy_date, self.repo.last_completed_trading_day())
        is_t1_locked = buy_date >= datetime.now().strftime("%Y-%m-%d") and self.repo.is_trading_day()

        # 移动止盈保护价：盈利超 3% 上移至成本微盈，盈利超 6% 上移至 +3%
        trailing = sl
        if pnl_pct >= 6.0:
            trailing = max(sl, round_price(cost * 1.03))
        elif pnl_pct >= 3.0:
            trailing = max(sl, round_price(cost * 1.005))

        invalid_price = min(sl, round_price(ma20 * 0.985))
        t1_note = "（注意：今日买入受T+1限制，最快次日可执行卖出）" if is_t1_locked else ""

        # 核心决策逻辑
        if cur_price <= sl or (cur_price < ma20 * 0.97 and pnl_pct < -2.0):
            conclusion = "建议止损" + t1_note
            op_price = f"止损参考 {cur_price:.2f}（止损线 {sl:.2f}）"
            reason = f"现价 {cur_price:.2f} 已跌破风险止损/关键支撑（成本 {cost:.2f}，当前浮亏 {pnl_pct:+.2f}%），属于趋势破坏而非正常回调，禁止继续补仓摊平。"
            trigger_cond = f"无法在1~2个交易日内快速收回 {sl:.2f} 上方"
            reverse_cond = f"仅当放量反包站回 {ma5:.2f} 上方才恢复观察"
            risk_hint = "不执行止损可能演变为深度套牢；严禁下跌途中盲目加仓抄底。"
            next_step = "在可卖条件下严格止损离场，保护本金。"
        elif cur_price >= tp2 or (pnl_pct >= 8.0 and rsi14 >= 78):
            conclusion = "建议止盈" + t1_note
            op_price = f"第二止盈目标 {tp2:.2f} 附近"
            reason = f"当前浮盈 {pnl_pct:+.2f}%（{pnl:+.2f}元），已达第二目标或RSI={rsi14:.0f}短线超买，建议落袋为安。"
            trigger_cond = f"触及 {tp2:.2f} 或冲高回落跌破 {trailing:.2f}"
            reverse_cond = "若放量封死涨停板可顺延次日再定"
            risk_hint = "高位放量滞涨易引发快速获利回吐。"
            next_step = "分批或全部止盈锁定利润。"
        elif cur_price >= tp1:
            conclusion = "可以考虑减仓" + t1_note
            op_price = f"第一止盈位 {tp1:.2f}（减仓一半，余仓移动止盈 {trailing:.2f}）"
            reason = f"现价 {cur_price:.2f} 已达第一止盈目标（浮盈 {pnl_pct:+.2f}%），先减仓兑现部分收益，余仓用移动止盈 {trailing:.2f} 博取第二目标 {tp2:.2f}。"
            trigger_cond = f"现价 >= {tp1:.2f}"
            reverse_cond = f"回落跌破移动保护价 {trailing:.2f} 则余仓全部清仓"
            risk_hint = "若不减仓锁定利润，遇大盘回落可能回吐全部浮盈。"
            next_step = f"减仓锁定收益，并将剩余仓位止损上调至 {trailing:.2f}。"
        elif hold_days > plan_days:
            if cur_price > ma5 and vol_r >= 1.0 and mkt["allow_trade"]:
                conclusion = "当前计划失效，需要重新评估（暂可设保护价持有）"
                op_price = f"保护止损 {trailing:.2f} / 目标 {tp1:.2f}"
                reason = f"已持仓 {hold_days} 个交易日，超过短线计划周期({plan_days}日)，但仍站稳5日线且大盘尚可，需重新设定止盈止损。"
                trigger_cond = f"跌破5日线 {ma5:.2f} 或大盘转弱则退出"
                reverse_cond = f"放量突破 {tp1:.2f} 兑现收益"
                risk_hint = "超期持仓会降低资金使用效率并暴露于系统性风险。"
                next_step = "若明日不能继续走强，建议按纪律退出。"
            else:
                conclusion = "当前计划失效，需要重新评估（建议择机退出）"
                op_price = f"现价 {cur_price:.2f} 附近"
                reason = f"已持仓 {hold_days} 个交易日超期，且动能减弱（现价 {cur_price:.2f}，MA5={ma5:.2f}），原短线逻辑已失效。"
                trigger_cond = "反弹无力即退出"
                reverse_cond = "放量中阳突破前高才重估"
                risk_hint = "横盘久盘必跌风险上升。"
                next_step = "择机平仓释放资金，严禁无限期死扛。"
        elif cur_price < cost and cur_price >= ma20 and cur_price > sl:
            conclusion = "暂时等待观察（正常回调区间，禁止补仓）"
            op_price = f"关键防守线 {sl:.2f}（MA20={ma20:.2f}）"
            reason = f"现价 {cur_price:.2f} 略低于成本 {cost:.2f}（{pnl_pct:+.2f}%），但仍在20日均线和止损线之上，属于缩量/正常回踩波动。"
            trigger_cond = f"守住 {sl:.2f} 且重新站回5日线 {ma5:.2f} 恢复持有信心"
            reverse_cond = f"若跌破止损线 {sl:.2f} 则无条件止损"
            risk_hint = "禁止因为价格低于成本而自动补仓摊低成本。"
            next_step = "保持现有仓位观察，绝不逆势加仓。"
        else:
            conclusion = "继续持有"
            op_price = f"移动保护 {trailing:.2f} | 第一止盈 {tp1:.2f}"
            reason = f"现价 {cur_price:.2f}（浮盈 {pnl_pct:+.2f}%，持仓 {hold_days}/{plan_days} 日），站稳均线趋势，大盘环境【{mkt['advice']}】。"
            trigger_cond = f"涨至 {tp1:.2f} 附近分批止盈"
            reverse_cond = f"跌破 {trailing:.2f} 触发保护止损"
            risk_hint = "短线波动随时可能发生，务必守住止损底线。"
            next_step = "继续持有并跟踪盘中异动与大盘情绪。"

        return {
            "code": code, "name": name, "cur_price": round(cur_price, 2),
            "pnl": pnl, "pnl_pct": pnl_pct, "hold_days": hold_days,
            "conclusion": conclusion, "op_price": op_price,
            "reason": reason, "trigger_cond": trigger_cond, "reverse_cond": reverse_cond,
            "risk_hint": risk_hint, "next_step": next_step,
            "tp1": tp1, "tp2": tp2, "sl": sl, "trailing": trailing, "invalid_price": invalid_price,
            "data_source": data_source, "data_time": data_time, "data_status": data_status,
            "market_advice": mkt["advice"],
        }

    # ------------------------------------------------------------------ 「我的持仓顾问」自然语言问答
    def ask_advisor(self, question: str) -> dict:
        """解析用户自然语言提问，结合真实行情、成本、行业、大盘与历史信号给出7要素回答。"""
        q = question.strip()
        if not q:
            return {"ok": False, "text": "请输入您想咨询的股票名称/代码及问题。"}

        # 1. 识别股票
        code, name = "", ""
        m_code = re.search(r"\b(\d{6})\b", q)
        names = self.repo.stock_names()
        if m_code:
            code = m_code.group(1)
            name = names.get(code, code)
        else:
            for c, n in names.items():
                if len(n) >= 2 and n in q:
                    code, name = c, n
                    break
        # 若未在提问中提到，尝试匹配当前唯一持仓
        holdings = self.list_holdings("open")
        matched_h = None
        if code:
            for h in holdings:
                if h["code"] == code:
                    matched_h = h
                    break
        elif len(holdings) == 1:
            matched_h = holdings[0]
            code, name = matched_h["code"], matched_h["name"]

        if not code:
            return {
                "ok": False,
                "text": "未能从您的问题中识别出具体股票名称或6位代码（例如：光洋股份 或 002708）。请补充股票名称或代码后再试。",
            }

        # 2. 提取成本价与数量（若提问中有提供，则优先按提问分析；若无数量则明确声明不编造盈亏金额）
        m_cost = re.search(r"(?:成本|买价|买入价|价格)[是为：:\s]*(\d+(?:\.\d+)?)", q)
        m_qty = re.search(r"(\d+)\s*股", q)
        has_qty = bool(m_qty) or (matched_h is not None)
        cost_price = float(m_cost.group(1)) if m_cost else (float(matched_h["cost_price"]) if matched_h else None)
        qty = int(m_qty.group(1)) if m_qty else (int(matched_h["qty"]) if matched_h else 0)

        # 构建临时/真实持仓对象交由统一诊断引擎评估
        if cost_price is None:
            hist = self.repo.get_hist(code, days=60)
            if hist.empty:
                return {"ok": False, "text": f"无法获取 {code} {name} 的有效历史行情，暂时无法给出可靠操作建议。"}
            cost_price = float(hist["close"].iloc[-1])

        temp_h = matched_h or {
            "code": code, "name": name, "buy_price": cost_price, "cost_price": cost_price,
            "qty": qty if qty > 0 else 100, "buy_date": datetime.now().strftime("%Y-%m-%d"),
            "plan_days": 5,
        }
        diag = self.evaluate_holding(temp_h)

        # 检查是否询问“跌到X元怎么办”或“加仓”
        m_target = re.search(r"跌到\s*(\d+(?:\.\d+)?)", q)
        extra_lines = []
        if m_target:
            tp = float(m_target.group(1))
            if tp <= diag["sl"]:
                extra_lines.append(f"针对假设「跌到 {tp:.2f} 元」：该价格已低于止损线 {diag['sl']:.2f} 元，属于趋势破坏，应按纪律止损退出，禁止抄底补仓。")
            else:
                extra_lines.append(f"针对假设「跌到 {tp:.2f} 元」：仍位于止损线 {diag['sl']:.2f} 元之上，可观察是否缩量企稳。")
        if "加仓" in q or "补仓" in q:
            if diag["cur_price"] and diag["cur_price"] < cost_price:
                extra_lines.append("针对「是否加仓」：当前处于浮亏状态，系统风控严禁亏损状态下补仓摊平成本！")
            else:
                extra_lines.append("针对「是否加仓」：仅在盈利且大盘偏强、总仓位未超单票45%上限且单笔新增风险不超2%时才可考虑。")

        qty_note = f"实际持仓 {qty} 股，当前浮盈 {diag['pnl']:+.2f} 元（{diag['pnl_pct']:+.2f}%）" if has_qty and diag["pnl"] is not None else "（您未提供具体持股数量，以下仅按单股价格分析，不编造持仓盈亏金额）"

        # 5分钟走势与历史同类信号
        m5 = self.repo.get_intraday_hist(code, period="5", ttl=120)
        m5_txt = f"5分钟K线最新时间 {m5.df['time'].iloc[-1]}" if (m5.ok and not m5.empty) else "暂无5分钟分钟线"

        answer = (
            f"【{code} {name} · 我的持仓顾问】\n"
            f"行情来源：{diag['data_source']}（{diag['data_status']}） | 行情时间：{diag['data_time']} | {m5_txt}\n"
            f"参考成本：{cost_price:.2f} 元 | 现价：{diag['cur_price']} 元 {qty_note}\n"
            f"--------------------------------------------------\n"
            f"- 操作结论：{diag['conclusion']}\n"
            f"- 操作价格：{diag['op_price']}（第一止盈 {diag['tp1']} | 第二止盈 {diag['tp2']} | 移动保护 {diag['trailing']} | 止损 {diag['sl']}）\n"
            f"- 判断理由：{diag['reason']}\n"
            f"- 触发条件：{diag['trigger_cond']}\n"
            f"- 反向条件：{diag['reverse_cond']}\n"
            f"- 风险提示：{diag['risk_hint']}\n"
            f"- 下一步：{diag['next_step']}\n"
        )
        if extra_lines:
            answer += "\n补充解答：\n" + "\n".join(f"• {x}" for x in extra_lines)

        # 本地 Ollama 可选语义解释（仅作辅助解读，规则计算仍为最终依据）
        if self.ai and self.ai.client.is_llm_configured():
            from ai.router import TEXT_SUMMARY_SCHEMA
            facts = {
                "股票": f"{code} {name}", "参考成本": cost_price, "现价": diag.get("cur_price"),
                "操作结论": diag.get("conclusion"), "止损": diag.get("sl"),
                "第一止盈": diag.get("tp1"), "第二止盈": diag.get("tp2"),
                "数据来源": diag.get("data_source"), "数据时间": diag.get("data_time"),
            }
            routed = self.ai.router.route(
                task_type="holding_diag", subject_id=f"{code}_{datetime.now():%Y-%m-%d}",
                system_prompt="你是持仓顾问助手，请基于规则结论用1~2句话补充风险提醒，严禁修改任何价格或建议违背止损纪律。",
                facts=facts, schema=TEXT_SUMMARY_SCHEMA,
            )
            if routed.get("ok") and routed.get("data"):
                answer += f"\n\n[{routed['provider']} 辅助解读] {routed['data']['summary']}"

        return {"ok": True, "diag": diag, "text": answer}
