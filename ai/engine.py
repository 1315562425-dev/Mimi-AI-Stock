"""AI 个股分析、市场环境评估与交易复盘引擎（V1.2 + V2.0）。

核心约束：
- 严禁语言模型编造价格与行情：所有数值（现价、均线、指标、买入区间、止损、止盈）均由程序从真实行情计算得出。
- 语言模型仅基于传入的 `facts` JSON 做定性研判、风险提示与复盘总结；若未配置或调用失败，则使用确定性规则分析引擎。
"""
from __future__ import annotations

import json

import pandas as pd

from ai.llm_client import LLMClient
from ai.router import CANDIDATE_COMPARE_SCHEMA, AIModelRouter, STOCK_ANALYSIS_SCHEMA, TEXT_SUMMARY_SCHEMA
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
        self.router = AIModelRouter(db, client=self.client, cfg=self.client.cfg)

    def reload_client(self) -> None:
        self.client = LLMClient(get_settings().get("ai"))
        self.router = AIModelRouter(self.db, client=self.client, cfg=self.client.cfg)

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
            routed = self.router.route(
                task_type="market_summary",
                subject_id=now_str()[:10],
                system_prompt="你是A股短线量化分析师，请基于提供的JSON客观总结今日大盘环境与仓位建议，禁止编造数据，评分不代表上涨概率。",
                facts=facts,
                schema=TEXT_SUMMARY_SCHEMA,
            )
            if routed["ok"] and routed["data"]:
                d = routed["data"]
                txt = f"{d['summary']}\n风险提示：{'；'.join(d['risk_points'])}\n操作建议：{d['action_hint']}"
                return {"regime": regime, "text": txt, "provider": routed["provider"], "facts": facts}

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
            routed = self.router.route(
                task_type="stock_explain",
                subject_id=f"{code}_{str(last['date'])}",
                system_prompt=SYSTEM_PROMPT + "\n评分仅代表量价趋势质量，不代表上涨概率；严禁修改止损止盈与仓位。",
                facts=facts,
                schema=STOCK_ANALYSIS_SCHEMA,
            )
            if routed["ok"] and routed["data"]:
                d = routed["data"]
                used_provider = routed["provider"]
                final_decision = d["decision"]
                final_text = (
                    f"[结论:{d['decision']}] 风险等级：{d['risk_level']}（{used_provider}）\n"
                    f"1. 综合研判：{d['summary']}\n"
                    f"2. 核心驱动：{'；'.join(d['key_drivers'])}\n"
                    f"3. 风险提示：{'；'.join(d['risk_points'])}\n"
                    f"4. 量化交易计划（不可由AI篡改）：买入区间 {plan['entry_low']}~{plan['entry_high']}，"
                    f"止损 {plan['stop_loss']}，止盈 {plan['take_profit']}（2R）。"
                )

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
            routed = self.router.route(
                task_type="daily_review",
                subject_id=trade_date,
                system_prompt="你是A股量化交易复盘教练。请基于提供的今日交易JSON，分析盈亏原因并给出明日纪律建议，严禁编造数据。",
                facts=payload,
                schema=TEXT_SUMMARY_SCHEMA,
            )
            if routed["ok"] and routed["data"]:
                d = routed["data"]
                txt = f"{d['summary']}\n风控复盘：{'；'.join(d['risk_points'])}\n明日建议：{d['action_hint']}"
                return txt, routed["provider"]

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

    # ------------------------------------------------------------------ DeepSeek 按需：第二意见 / 公告新闻风险复核
    def second_opinion_stock(self, facts: dict, is_manual: bool = True) -> dict:
        code = str(facts.get("代码", ""))
        trade_date = str(facts.get("日期", now_str()[:10]))
        if not facts or not code:
            return {"ok": False, "provider": "rule", "text": "资料不足，无法进行第二意见复核。"}
        routed = self.router.route(
            task_type="second_opinion",
            subject_id=f"{code}_{trade_date}",
            system_prompt=SYSTEM_PROMPT + "\n请作为独立第二意见复核潜在追高、假突破与量价背离风险，严禁编造数据或修改止损止盈。",
            facts=facts,
            schema=STOCK_ANALYSIS_SCHEMA,
            is_manual=is_manual,
        )
        if routed["ok"] and routed["data"]:
            d = routed["data"]
            txt = f"[{routed['provider']} 第二意见: {d['decision']} | 风险:{d['risk_level']}]\n{d['summary']}\n风险点：{'；'.join(d['risk_points'])}"
            return {"ok": True, "provider": routed["provider"], "data": d, "text": txt, "cached": routed.get("cached", False)}
        return {"ok": False, "provider": "rule", "text": f"未调用云端第二意见（{routed.get('reason', '已降级')}），请以本地量化与规则结论为准。"}

    def analyze_news_or_announcement(self, code: str, title: str, source: str, published_at: str, content: str, is_manual: bool = True) -> dict:
        if not title.strip() or not source.strip() or not published_at.strip() or not content.strip():
            return {"ok": False, "provider": "rule", "text": "资料不足：缺少公告/新闻标题、来源、发布时间或正文摘要，禁止编造分析。"}
        facts = {
            "代码": code, "标题": title.strip(), "来源": source.strip(),
            "发布时间": published_at.strip(), "正文摘要": content.strip()[:2000],
        }
        routed = self.router.route(
            task_type="news_risk",
            subject_id=f"{code}_{published_at[:10]}",
            system_prompt="你是A股公告与新闻风险分析师，仅基于提供的真实标题、来源、时间与摘要给出利好/利空与风险提示，严禁编造数据。",
            facts=facts,
            schema=TEXT_SUMMARY_SCHEMA,
            is_manual=is_manual,
        )
        if routed["ok"] and routed["data"]:
            d = routed["data"]
            txt = f"[{routed['provider']} | 来源:{source} @ {published_at}]\n{d['summary']}\n风险：{'；'.join(d['risk_points'])}\n提示：{d['action_hint']}"
            return {"ok": True, "provider": routed["provider"], "data": d, "text": txt}
        return {"ok": False, "provider": "rule", "text": f"来源:{source} @ {published_at} | 摘要：{content[:120]}（模型未启用或已降级：{routed.get('reason', '')}）"}

    # ------------------------------------------------------------------ 阶段2：量化引擎 + AI 独立意见对照
    @staticmethod
    def _alignment_label(quant_signal: int, quant_score: float, ai_decision: str) -> str:
        quant_bull = (int(quant_signal) == 1 and float(quant_score) >= 60.0)
        if quant_bull and ai_decision == "买入":
            return "一致(偏积极)"
        if (not quant_bull) and ai_decision in ("观望", "回避"):
            return "一致(偏谨慎)"
        if quant_bull and ai_decision in ("观望", "回避"):
            return "分歧(AI偏谨慎)"
        return "分歧(AI偏积极)"

    def compare_quant_and_ai(
        self,
        candidates: list[dict],
        market_regime: str = "震荡",
        data_source: str = "unknown",
        data_time: str = "",
        max_n: int = 5,
        strict_llm: bool = False,
    ) -> list[dict]:
        """对每日 3~5 只候选股生成独立 AI 对照意见（不修改任何量化评分、止损、仓位或交易规则）。
        strict_llm=True 时（用于每日精选卡片）：优先复用 ai_signal_eval/kv 缓存；若大模型不可用则明确标记「AI暂不可用」，绝不用规则文字冒充大模型。
        """
        results: list[dict] = []
        for row in (candidates or [])[:max_n]:
            code = str(row.get("code", "")).zfill(6)
            name = str(row.get("name", code))
            td = str(row.get("trade_date", data_time or now_str()[:10]))
            score = float(row.get("score") or 0.0)
            sig = int(row.get("signal") if row.get("signal") is not None else 1)
            close = float(row.get("close") or row.get("price") or 0.0)
            pct_chg = float(row.get("pct_chg") or 0.0)
            sector = str(row.get("sector") or "未知")
            sec_rank = row.get("sector_rank")
            vol_ratio = row.get("vol_ratio")
            rsi14 = row.get("rsi14")
            reasons = str(row.get("reasons") or row.get("explain_line") or "")
            risk_hint = str(row.get("risk_hint") or "")
            entry_low = row.get("entry_low")
            entry_high = row.get("entry_high")
            stop_loss = row.get("stop_loss")
            take_profit = row.get("take_profit") or row.get("tp1")

            facts = {
                "代码": code, "名称": name, "日期": td,
                "收盘价": close, "涨跌幅%": pct_chg,
                "量化评分": score, "量化信号": sig,
                "所属行业": sector, "行业排名": sec_rank,
                "量比": vol_ratio, "RSI14": rsi14,
                "技术依据": reasons, "量化风险提示": risk_hint,
                "买入区间": f"{entry_low}~{entry_high}",
                "止损": stop_loss, "止盈": take_profit,
                "大盘环境": market_regime,
                "数据来源": data_source, "数据时间": data_time or td,
            }
            input_summary = f"{code} {name} 收盘{close}({pct_chg:+.2f}%) 评分{score} 行业{sector} 量比{vol_ratio}"
            quant_bull = (sig == 1 and score >= 60.0)

            # 1. strict_llm 模式优先检查 ai_signal_eval 已有同日同股真实 LLM 记录
            if strict_llm:
                existing_eval = self.db.query_one(
                    "SELECT * FROM ai_signal_eval WHERE trade_date=? AND code=?", (td, code)
                )
                if existing_eval and str(existing_eval.get("ai_model", "")).startswith(("ollama:", "deepseek:")):
                    dec = str(existing_eval["ai_decision"])
                    results.append({
                        "code": code, "name": name, "trade_date": td,
                        "quant_score": score, "quant_signal": sig,
                        "quant_opinion": "买入参考" if quant_bull else "观望/不达标",
                        "close": close, "pct_chg": pct_chg,
                        "entry_zone": f"{entry_low} ~ {entry_high}",
                        "stop_loss": stop_loss, "take_profit": take_profit,
                        "ai_available": True,
                        "ai_decision": dec,
                        "ai_risk_level": "高" if existing_eval.get("ai_major_risk") else "中",
                        "major_risk": bool(existing_eval.get("ai_major_risk")),
                        "major_risk_note": "已命中当日历史AI评估记录" if not existing_eval.get("ai_major_risk") else "存在重大风险警示，请谨慎控制仓位",
                        "keep_watching": "继续观察" if dec == "买入" else "谨慎观察",
                        "alignment": str(existing_eval.get("ai_alignment") or self._alignment_label(sig, score, dec)),
                        "ai_detail": {
                            "market_env": f"大盘环境【{market_regime}】",
                            "sector_continuity": f"行业【{sector}】",
                            "volume_price_trend": reasons or "见量化拆解",
                            "bull_and_risks": risk_hint or "见风险分析",
                            "no_chase_condition": f"高于 {entry_high} 不追高",
                            "keep_watching": "继续观察" if dec == "买入" else "谨慎观察",
                            "evidence_and_time": f"复用 {existing_eval.get('created_at', td)} 缓存记录",
                        },
                        "model_name": str(existing_eval["ai_model"]),
                        "elapsed_ms": 0,
                        "generated_at": str(existing_eval.get("created_at") or td),
                        "data_source": str(existing_eval.get("data_source") or data_source),
                        "data_time": str(existing_eval.get("data_time") or td),
                        "input_summary": input_summary,
                        "cached": True,
                        "facts": facts,
                    })
                    continue

            # 规则引擎保底模板
            rule_dec = "买入" if (quant_bull and market_regime != "偏弱" and (rsi14 is None or float(rsi14) <= 78)) else ("观望" if score >= 50 else "回避")
            has_major_risk = bool((rsi14 is not None and float(rsi14) > 80) or pct_chg > 8.5 or (market_regime == "偏弱" and score < 75))
            rule_major_note = "存在超买/高位追涨或弱市分歧风险，谨防回撤" if has_major_risk else "未发现重大一票否决风险，仍需严格执行止损"
            rule_data = {
                "decision": rule_dec,
                "risk_level": "高" if has_major_risk else ("低" if score >= 75 else "中"),
                "major_risk": has_major_risk,
                "major_risk_note": rule_major_note,
                "market_env": f"大盘环境【{market_regime}】，建议控制仓位与单笔2%风险。",
                "sector_continuity": f"所属行业【{sector}】（排名 {sec_rank if sec_rank is not None else '未知'}），需观察次日板块前排资金承接。",
                "volume_price_trend": f"量化依据：{reasons or '暂无'}；量比 {vol_ratio}，RSI14={rsi14}。",
                "bull_and_risks": f"优势：{reasons or '均线结构尚可'}；风险：{risk_hint or '防范大盘波动'}。",
                "no_chase_condition": f"若次日高开超过买入区间上沿 {entry_high} 元或放量滞涨，禁止追高。",
                "keep_watching": "继续观察" if quant_bull else "谨慎观察",
                "evidence_and_time": f"依据量化事实表（来源：{data_source}，时间：{data_time or td}）。",
            }

            used_provider = "rule"
            cached = False
            elapsed_ms = 0
            ai_available = False
            ai_data = rule_data
            if self.client.is_llm_configured():
                routed = self.router.route(
                    task_type="stock_explain",
                    subject_id=f"cmp_{code}_{td}",
                    system_prompt=(
                        "你是A股短线量化独立风控与解释助手。请严格基于提供的真实JSON输出结构化对照意见。"
                        "严禁编造价格、公告或新闻；严禁把评分解释为上涨概率或确定性预测；严禁修改止损、止盈与仓位。"
                    ),
                    facts=facts,
                    schema=CANDIDATE_COMPARE_SCHEMA,
                )
                elapsed_ms = int(routed.get("elapsed_ms") or 0)
                if routed.get("ok") and routed.get("data"):
                    ai_data = routed["data"]
                    used_provider = routed["provider"]
                    cached = bool(routed.get("cached", False))
                    ai_available = True

            if strict_llm and not ai_available:
                results.append({
                    "code": code, "name": name, "trade_date": td,
                    "quant_score": score, "quant_signal": sig,
                    "quant_opinion": "买入参考" if quant_bull else "观望/不达标",
                    "close": close, "pct_chg": pct_chg,
                    "entry_zone": f"{entry_low} ~ {entry_high}",
                    "stop_loss": stop_loss, "take_profit": take_profit,
                    "ai_available": False,
                    "ai_decision": "AI暂不可用",
                    "ai_risk_level": "--",
                    "major_risk": False,
                    "major_risk_note": "Ollama 未启动或请求失败，已保留原量化推荐（不使用规则文字冒充大模型）",
                    "keep_watching": "以量化信号为准",
                    "alignment": "AI暂不可用",
                    "ai_detail": None,
                    "model_name": "AI暂不可用",
                    "elapsed_ms": elapsed_ms,
                    "generated_at": now_str(),
                    "data_source": data_source,
                    "data_time": data_time or td,
                    "input_summary": input_summary,
                    "cached": False,
                    "facts": facts,
                })
                continue

            alignment = self._alignment_label(sig, score, ai_data["decision"])
            gen_ts = now_str()
            try:
                self.db.execute(
                    "INSERT OR IGNORE INTO ai_signal_eval("
                    "trade_date,code,name,quant_score,quant_signal,rec_price,data_source,data_time,"
                    "ai_decision,ai_model,ai_alignment,ai_major_risk,ai_elapsed_ms,ai_cached,created_at) "
                    "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (
                        td, code, name, score, sig, close, data_source, data_time or td,
                        ai_data["decision"], used_provider, alignment,
                        1 if ai_data["major_risk"] else 0, elapsed_ms, 1 if cached else 0, gen_ts,
                    ),
                )
            except Exception:  # noqa: BLE001
                pass

            results.append({
                "code": code,
                "name": name,
                "trade_date": td,
                "quant_score": score,
                "quant_signal": sig,
                "quant_opinion": "买入参考" if quant_bull else "观望/不达标",
                "close": close,
                "pct_chg": pct_chg,
                "entry_zone": f"{entry_low} ~ {entry_high}",
                "stop_loss": stop_loss,
                "take_profit": take_profit,
                "ai_available": ai_available,
                "ai_decision": ai_data["decision"],
                "ai_risk_level": ai_data["risk_level"],
                "major_risk": bool(ai_data["major_risk"]),
                "major_risk_note": ai_data["major_risk_note"],
                "keep_watching": ai_data["keep_watching"],
                "alignment": alignment,
                "ai_detail": ai_data,
                "model_name": used_provider,
                "elapsed_ms": elapsed_ms,
                "generated_at": gen_ts,
                "data_source": data_source,
                "data_time": data_time or td,
                "input_summary": input_summary,
                "cached": cached,
                "facts": facts,
            })
        return results
