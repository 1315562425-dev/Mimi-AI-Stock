"""AI 个股分析、市场环境评估与交易复盘引擎（V1.2 + V2.0）。

核心约束：
- 严禁语言模型编造价格与行情：所有数值（现价、均线、指标、买入区间、止损、止盈）均由程序从真实行情计算得出。
- 语言模型仅基于传入的 `facts` JSON 做定性研判、风险提示与复盘总结；若未配置或调用失败，则使用确定性规则分析引擎。
"""
from __future__ import annotations

import json

import pandas as pd

from ai.llm_client import LLMClient
from config.settings import get_settings
from database.db import Database, now_str
from strategies.indicators import add_indicators
from strategies.screener import build_trade_plan, score_latest_bar

SYSTEM_PROMPT = (
    "你是严谨的A股短线量化交易分析师（持仓周期1-5个交易日，平衡型风格，严格T+1）。\n"
    "规则：\n"
    "1. 你只能引用用户提供的 JSON 真实数据，严禁编造任何价格、涨跌幅、成交量或新闻。\n"
    "2. 买入区间、止损价、止盈价已由量化规则计算好，请直接沿用。\n"
    "3. 首行必须明确输出结论标签之一：[结论:买入] 或 [结论:观望] 或 [结论:回避]。\n"
    "4. 给出：趋势与买点判断、持仓计划(1-5日)、明确的不交易/风险理由。"
)


def _extract_decision(text: str, fallback: str) -> str:
    for tag in ("买入", "观望", "回避"):
        if f"[结论:{tag}]" in text or f"结论：{tag}" in text or f"结论:{tag}" in text:
            return tag
    return fallback


class AIAnalyzer:
    def __init__(self, db: Database, client: LLMClient | None = None):
        self.db = db
        self.client = client or LLMClient()

    def reload_client(self) -> None:
        self.client = LLMClient(get_settings().get("ai"))

    # ------------------------------------------------------------------ 市场环境分析
    def analyze_market(self, indices: pd.DataFrame, activity: dict | None, hot_sectors: pd.DataFrame) -> dict:
        sh = indices[indices["code"] == "000001"].iloc[0].to_dict() if not indices.empty and (indices["code"] == "000001").any() else {}
        cyb = indices[indices["code"] == "399006"].iloc[0].to_dict() if not indices.empty and (indices["code"] == "399006").any() else {}
        sh_pct = float(sh.get("pct_chg", 0) or 0)
        up = float((activity or {}).get("up", 0) or 0)
        down = float((activity or {}).get("down", 0) or 0)
        zt = float((activity or {}).get("limit_up", 0) or 0)
        dt = float((activity or {}).get("limit_down", 0) or 0)

        if sh_pct >= 0.5 and up > down and dt <= 15:
            regime = "偏强"
            advice = "可按计划正常参与强势股，单笔风险控制在2%以内。"
        elif sh_pct <= -1.0 or dt >= 30 or (up + down > 0 and up / (up + down) < 0.30):
            regime = "偏弱"
            advice = "市场赚钱效应偏弱，建议降低仓位或仅轻仓试错，严格止损。"
        else:
            regime = "震荡"
            advice = "结构性震荡行情，优先选择热点板块内放量突破标的，快进快出。"

        top_sec = hot_sectors["name"].head(5).tolist() if hot_sectors is not None and not hot_sectors.empty else []
        facts = {
            "上证涨跌幅": sh.get("pct_chg"),
            "创业板涨跌幅": cyb.get("pct_chg"),
            "上涨家数": up,
            "下跌家数": down,
            "涨停家数": zt,
            "跌停家数": dt,
            "领涨板块": top_sec,
            "规则判定环境": regime,
        }
        rule_text = (
            f"大盘环境：{regime}（上证 {sh_pct:+.2f}%，上涨 {int(up)} 家 / 下跌 {int(down)} 家，"
            f"涨停 {int(zt)} 家 / 跌停 {int(dt)} 家）。\n"
            f"热点主线：{('、'.join(top_sec)) if top_sec else '暂无板块数据'}。\n"
            f"操作建议：{advice}"
        )

        if self.client.is_llm_configured():
            ok, llm_text, used = self.client.chat(
                "你是A股短线量化分析师，请基于提供的JSON客观总结今日大盘环境与仓位建议，禁止编造数据。",
                json.dumps(facts, ensure_ascii=False),
            )
            if ok:
                return {"regime": regime, "text": llm_text, "provider": used, "facts": facts}

        return {"regime": regime, "text": rule_text, "provider": "rule", "facts": facts}

    # ------------------------------------------------------------------ 个股分析
    def analyze_stock(
        self,
        code: str,
        name: str,
        hist_df: pd.DataFrame,
        sector: str = "",
        sector_rank: int | None = None,
        lhb_net_buy: float = 0.0,
        market_regime: str = "震荡",
        min5_df: pd.DataFrame | None = None,
    ) -> dict:
        if hist_df is None or len(hist_df) < 25:
            return {
                "code": code, "name": name, "decision": "回避", "score": 0.0,
                "plan": {}, "facts": {}, "provider": "rule",
                "ai_text": "[结论:回避]\n历史日线不足 25 个交易日，无法验证趋势与波动率，禁止交易。",
            }

        ind = add_indicators(hist_df)
        last = ind.iloc[-1]
        cfg_st = get_settings().get("strategy")
        score, sig, reasons = score_latest_bar(last, sector_rank=sector_rank, lhb_net_buy=lhb_net_buy, cfg_strategy=cfg_st)
        plan = build_trade_plan(last, cfg_strategy=cfg_st)

        close = float(last["close"])
        ma20 = float(last["ma20"])
        rsi14 = float(last["rsi14"]) if not pd.isna(last.get("rsi14")) else 50.0
        vol_r = float(last["vol_ratio5"]) if not pd.isna(last.get("vol_ratio5")) else 1.0
        ret5 = float(last["ret5"]) * 100 if not pd.isna(last.get("ret5")) else 0.0

        # 规则判定默认结论与不交易理由
        no_trade_reasons: list[str] = []
        if score < cfg_st.get("min_score", 60):
            no_trade_reasons.append(f"综合评分 {score} 低于门槛 {cfg_st.get('min_score', 60)}")
        if close < ma20:
            no_trade_reasons.append("收盘跌破20日均线，中期趋势转弱")
        if rsi14 > 80:
            no_trade_reasons.append(f"RSI14={rsi14:.1f} 处于超买区，短线追高盈亏比不佳")
        if ret5 > 25:
            no_trade_reasons.append(f"近5日涨幅已达 {ret5:.1f}%，存在获利回吐风险")
        if market_regime == "偏弱" and score < 75:
            no_trade_reasons.append("大盘环境偏弱，非高分龙头不宜激进开仓")

        if sig and not no_trade_reasons:
            rule_decision = "买入"
        elif score >= 50 and close >= ma20:
            rule_decision = "观望"
        else:
            rule_decision = "回避"

        # 5分钟走势摘要（仅使用真实分钟数据，缺失时明确标明）
        intraday_summary = "暂无分钟级数据"
        if min5_df is not None and len(min5_df) >= 6:
            m_tail = min5_df.tail(12)
            m_chg = (float(m_tail["close"].iloc[-1]) / float(m_tail["close"].iloc[0]) - 1) * 100
            intraday_summary = f"近1小时(5m)涨跌 {m_chg:+.2f}%，最新时间 {m_tail['time'].iloc[-1]}"

        # 同类历史信号表现（来自 signal_history）
        sim_rows = self.db.query(
            "SELECT ret_5d FROM signal_history WHERE track_status='completed' AND score BETWEEN ? AND ?",
            (max(0, score - 10), min(100, score + 10)),
        )
        if sim_rows:
            sim_rets = [float(r["ret_5d"]) for r in sim_rows if r["ret_5d"] is not None]
            sim_summary = f"相近评分区间历史样本 {len(sim_rets)} 只，5日均收益 {sum(sim_rets)/len(sim_rets):+.2f}%" if sim_rets else "暂无已完结同类历史信号"
        else:
            sim_summary = "暂无已完结同类历史信号"

        risk_level = "高" if (len(no_trade_reasons) >= 2 or rsi14 > 78 or ret5 > 20) else ("低" if score >= 75 and market_regime != "偏弱" else "中")

        facts = {
            "代码": code, "名称": name, "日期": str(last["date"]),
            "收盘价": plan["ref_close"], "涨跌幅%": round(float(last.get("pct") or 0), 2),
            "MA5": round(float(last["ma5"]), 2) if not pd.isna(last.get("ma5")) else None,
            "MA10": round(float(last["ma10"]), 2) if not pd.isna(last.get("ma10")) else None,
            "MA20": round(ma20, 2),
            "量比(5日)": round(vol_r, 2),
            "换手率%": round(float(last["turnover"]), 2) if not pd.isna(last.get("turnover")) else None,
            "RSI14": round(rsi14, 1),
            "近5日涨幅%": round(ret5, 2),
            "分钟级走势": intraday_summary,
            "所属行业": sector or "未知",
            "行业热度排名": sector_rank,
            "龙虎榜净买": lhb_net_buy,
            "大盘环境": market_regime,
            "同类历史信号表现": sim_summary,
            "风险等级": risk_level,
            "量化评分": score,
            "技术依据": reasons,
            "交易计划": plan,
            "风险与不交易提示": no_trade_reasons,
        }

        rule_text = self._format_rule_stock_report(rule_decision, facts)
        used_provider = "rule"
        final_text = rule_text
        final_decision = rule_decision

        if self.client.is_llm_configured():
            ok, llm_text, used = self.client.chat(SYSTEM_PROMPT, json.dumps(facts, ensure_ascii=False, indent=2))
            if ok:
                used_provider = used
                final_text = llm_text
                final_decision = _extract_decision(llm_text, rule_decision)

        self.db.execute(
            "INSERT INTO ai_analysis(trade_date,code,name,provider,decision,plan,facts,ai_text,created_at) "
            "VALUES(?,?,?,?,?,?,?,?,?)",
            (
                str(last["date"]), code, name, used_provider, final_decision,
                json.dumps(plan, ensure_ascii=False),
                json.dumps(facts, ensure_ascii=False),
                final_text, now_str(),
            ),
        )

        return {
            "code": code, "name": name, "trade_date": str(last["date"]),
            "decision": final_decision, "score": score,
            "plan": plan, "facts": facts, "provider": used_provider, "ai_text": final_text,
        }

    @staticmethod
    def _format_rule_stock_report(decision: str, f: dict) -> str:
        p = f["交易计划"]
        reasons = "、".join(f["技术依据"]) if f["技术依据"] else "暂无明显优势特征"
        no_trade = "；".join(f["风险与不交易提示"]) if f["风险与不交易提示"] else "当前未触发强制风控否决，但仍需防范大盘系统性回落。"
        return (
            f"[结论:{decision}] 风险等级：{f.get('风险等级','中')}\n"
            f"1. 趋势与评分：{f['代码']} {f['名称']} 最新收盘 {f['收盘价']}（{f['涨跌幅%']:+.2f}%），"
            f"量化评分 {f['量化评分']}/100，大盘环境【{f['大盘环境']}】。\n"
            f"   主要依据：{reasons}。\n"
            f"   分钟走势：{f.get('分钟级走势','暂无')} | 同类历史：{f.get('同类历史信号表现','暂无')}。\n"
            f"2. 买入条件与区间：次日若未大幅高开，可在 {p['entry_low']} ~ {p['entry_high']} 元区间分批关注（T+1，当日买入不可当日卖出）。\n"
            f"3. 止损与止盈：初始止损 {p['stop_loss']} 元（-{p['stop_pct']}%），目标止盈 {p['take_profit']} 元（盈亏比 {p['reward_risk']}:1）。\n"
            f"4. 持仓计划（1~5日）：浮盈达 1R 后止损上移至成本价保本；第 5 个交易日收盘前未达止盈则按纪律平仓。\n"
            f"5. 不交易/风险理由：{no_trade}"
        )

    # ------------------------------------------------------------------ 每日复盘与错题分析
    def review_trades(self, trade_date: str, summary: dict, trades: list[dict]) -> tuple[str, str]:
        """返回 (review_text, provider)。"""
        payload = {"日期": trade_date, "账户统计": summary, "今日平仓交易": trades}
        if self.client.is_llm_configured():
            ok, llm_text, used = self.client.chat(
                "你是A股量化交易复盘教练。请基于提供的今日交易JSON，分析盈亏原因、是否存在追高/止损不果断等交易错误，并给出明日策略改进建议。严禁编造数据。",
                json.dumps(payload, ensure_ascii=False, indent=2),
            )
            if ok:
                return llm_text, used

        if not trades:
            txt = (
                f"今日（{trade_date}）无平仓交易。"
                f"当前总资产 {summary.get('total', 0):.2f} 元，累计收益率 {summary.get('cum_return', 0):+.2f}%，"
                f"最大回撤 {summary.get('max_drawdown', 0):.2f}%。继续严格执行选股评分与2%单笔风险纪律。"
            )
            return txt, "rule"

        wins = [t for t in trades if (t.get("pnl") or 0) > 0]
        losses = [t for t in trades if (t.get("pnl") or 0) <= 0]
        lines = [f"今日平仓 {len(trades)} 笔：盈利 {len(wins)} 笔，亏损 {len(losses)} 笔。"]
        for t in losses:
            lines.append(
                f"- 亏损复盘 {t['code']} {t['name']}：买入 {t['buy_price']} -> 卖出 {t['sell_price']}，"
                f"盈亏 {t['pnl']:+.2f} 元（{t['sell_reason']}）。建议核查入场时是否偏离均线或大盘转弱。"
            )
        for t in wins:
            lines.append(
                f"- 盈利复盘 {t['code']} {t['name']}：盈亏 {t['pnl']:+.2f} 元（{t['sell_reason']}），执行了预设纪律。"
            )
        return "\n".join(lines), "rule"
