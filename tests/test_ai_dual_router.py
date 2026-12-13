"""双模型路由（Ollama + DeepSeek）单元测试：路由、限额、计费、缓存、Schema校验与三级降级。"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from unittest.mock import MagicMock, patch

import pandas as pd

from ai.engine import AIAnalyzer
from ai.llm_client import LLMClient, resolve_deepseek_api_key
from ai.router import (
    STOCK_ANALYSIS_SCHEMA,
    AIModelRouter,
    estimate_deepseek_cost_rmb,
    validate_structured_json,
)
from database.db import Database


def _sample_hist(n: int = 40) -> pd.DataFrame:
    dates = pd.bdate_range("2026-10-01", periods=n).strftime("%Y-%m-%d").tolist()
    c = 10.0
    rows = []
    for i, d in enumerate(dates):
        c = round(c * 1.008, 2)
        rows.append({
            "date": d, "open": c * 0.99, "high": c * 1.02, "low": c * 0.98,
            "close": c, "volume": 2e6 * (1.8 if i == n - 1 else 1.0),
            "amount": 2e8, "turnover": 5.0, "pct_chg": 0.8,
        })
    return pd.DataFrame(rows)


def test_validate_structured_json_rejects_bad_outputs():
    assert not validate_structured_json("", STOCK_ANALYSIS_SCHEMA)[0]
    assert not validate_structured_json("{bad json", STOCK_ANALYSIS_SCHEMA)[0]
    assert not validate_structured_json('{"decision":"买入"}', STOCK_ANALYSIS_SCHEMA)[0]
    assert not validate_structured_json(
        json.dumps({"decision": "满仓梭哈", "risk_level": "低", "summary": "x", "key_drivers": [], "risk_points": []}),
        STOCK_ANALYSIS_SCHEMA,
    )[0]
    assert not validate_structured_json(
        json.dumps({"decision": "买入", "risk_level": "低", "summary": "x", "key_drivers": "not_list", "risk_points": []}),
        STOCK_ANALYSIS_SCHEMA,
    )[0]
    ok, obj, err = validate_structured_json(
        json.dumps({"decision": "观望", "risk_level": "中", "summary": "量价平稳", "key_drivers": ["MA20支撑"], "risk_points": ["缩量"]}),
        STOCK_ANALYSIS_SCHEMA,
    )
    assert ok and obj["decision"] == "观望" and err == ""


def test_ollama_offline_degrades_to_rule():
    db = Database(":memory:")
    cfg = {"provider": "dual", "ollama_url": "http://127.0.0.1:19999", "ollama_model": "qwen3:8b", "timeout": 1}
    ai = AIAnalyzer(db, client=LLMClient(cfg))
    res = ai.analyze_stock("000001", "平安银行", _sample_hist())
    assert res["provider"] == "rule"
    assert res["decision"] in ("买入", "观望", "回避")
    assert res["plan"]["stop_loss"] > 0


def test_deepseek_routing_cache_quota_and_errors(monkeypatch):
    db = Database(":memory:")
    monkeypatch.setenv("DEEPSEEK_API_KEY", "sk-test-secret-do-not-log")
    cfg = {
        "provider": "dual",
        "base_url": "https://api.deepseek.com/v1",
        "model": "deepseek-flash",
        "ollama_url": "http://127.0.0.1:19999",
        "ollama_model": "qwen3:8b",
        "deepseek_enabled": True,
        "deepseek_daily_auto_limit": 2,
        "deepseek_daily_budget_rmb": 0.50,
        "usd_to_rmb": 7.2,
    }
    router = AIModelRouter(db, cfg=cfg)
    assert resolve_deepseek_api_key(cfg) == "sk-test-secret-do-not-log"

    valid_payload = json.dumps({
        "decision": "观望", "risk_level": "中",
        "summary": "量价正常，不追高。", "key_drivers": ["站上MA20"], "risk_points": ["大盘震荡"],
    }, ensure_ascii=False)

    def _side_effect(url, **kwargs):
        if "19999" in url:
            raise ConnectionError("Ollama offline")
        m = MagicMock()
        m.status_code = 200
        m.json.return_value = {
            "choices": [{"message": {"content": valid_payload}}],
            "usage": {"prompt_tokens": 1000, "completion_tokens": 200, "prompt_cache_hit_tokens": 500},
        }
        return m

    with patch("ai.llm_client.requests.post", side_effect=_side_effect) as post_mock:
        r1 = router.route("second_opinion", "000001_2026-12-13", "sys", {"code": "000001"}, STOCK_ANALYSIS_SCHEMA, is_manual=False)
        assert r1["ok"] and r1["provider"] == "deepseek:deepseek-flash" and not r1["cached"]
        # 重复请求命中缓存，不再调用 API
        r2 = router.route("second_opinion", "000001_2026-12-13", "sys", {"code": "000001"}, STOCK_ANALYSIS_SCHEMA, is_manual=False)
        assert r2["ok"] and r2["cached"]
        assert sum(1 for c in post_mock.call_args_list if "deepseek" in c.args[0]) == 1

        # 第 2 次不同 payload 自动调用
        r3 = router.route("news_risk", "000002_2026-12-13", "sys", {"code": "000002"}, STOCK_ANALYSIS_SCHEMA, is_manual=False)
        assert r3["ok"]
        assert sum(1 for c in post_mock.call_args_list if "deepseek" in c.args[0]) == 2

        # 超过每日自动上限 (2次) 后，DeepSeek 自动调用被拦截（不再请求 deepseek URL）并降级
        r4 = router.route("news_risk", "000003_2026-12-13", "sys", {"code": "000003"}, STOCK_ANALYSIS_SCHEMA, is_manual=False)
        assert not r4["ok"] and r4["provider"] == "rule"
        assert "上限" in r4["reason"]
        assert sum(1 for c in post_mock.call_args_list if "deepseek" in c.args[0]) == 2

    # 验证 401 / 402 错误处理（不泄露 Key）
    for code_err, expected_msg in [(401, "401"), (402, "402")]:
        err_resp = MagicMock()
        err_resp.status_code = code_err
        with patch("ai.llm_client.requests.post", return_value=err_resp):
            ok, msg, prov, _ = router.client.chat_with_meta("sys", "usr", target="openai")
            assert not ok and expected_msg in msg and prov == "rule"
            assert "sk-test-secret" not in msg


def test_deepseek_pricing_and_missing_news_guard():
    peak_dt = datetime(2026, 12, 11, 2, 0, tzinfo=timezone.utc)      # 周五高峰
    off_dt = datetime(2026, 12, 13, 12, 0, tzinfo=timezone.utc)      # 周日错峰
    usage = {"prompt_tokens": 1_000_000, "completion_tokens": 1_000_000, "prompt_cache_hit_tokens": 0}
    c_peak = estimate_deepseek_cost_rmb(usage, "deepseek-flash", usd_to_rmb=7.2, now_utc=peak_dt)
    c_off = estimate_deepseek_cost_rmb(usage, "deepseek-flash", usd_to_rmb=7.2, now_utc=off_dt)
    assert c_peak == round((0.30 + 1.20) * 7.2, 6)
    assert c_off == round((0.15 + 0.60) * 7.2, 6)

    db = Database(":memory:")
    ai = AIAnalyzer(db, client=LLMClient({"provider": "rule"}))
    bad_news = ai.analyze_news_or_announcement("000001", "", "公告", "2026-12-13", "正文")
    assert not bad_news["ok"] and "资料不足" in bad_news["text"]


def test_quant_and_ai_compare_alignment_cache_and_fallback():
    db = Database(":memory:")
    cand = {
        "trade_date": "2026-12-13", "code": "000001", "name": "平安银行",
        "score": 82.0, "signal": 1, "close": 11.20, "pct_chg": 3.5,
        "sector": "银行", "sector_rank": 3, "vol_ratio": 1.8, "rsi14": 62.0,
        "reasons": "均线多头排列；放量突破", "risk_hint": "控制仓位",
        "entry_low": 11.09, "entry_high": 11.42, "stop_loss": 10.64, "take_profit": 12.32,
    }

    # 1. Ollama 离线时自动回退规则引擎，不修改任何量化参数
    offline_cfg = {"provider": "dual", "ollama_url": "http://127.0.0.1:19999", "ollama_model": "qwen3:8b", "timeout": 1}
    ai_off = AIAnalyzer(db, client=LLMClient(offline_cfg))
    res_off = ai_off.compare_quant_and_ai([cand], market_regime="震荡", data_source="eastmoney", data_time="2026-12-13 15:00:00")
    assert len(res_off) == 1
    r0 = res_off[0]
    assert r0["model_name"] == "rule"
    assert r0["quant_score"] == 82.0 and r0["stop_loss"] == 10.64 and r0["take_profit"] == 12.32
    assert r0["alignment"] == "一致(偏积极)"
    assert all(k in r0["ai_detail"] for k in (
        "market_env", "sector_continuity", "volume_price_trend",
        "bull_and_risks", "no_chase_condition", "keep_watching", "evidence_and_time"
    ))

    # 2. 模拟 Ollama 返回「回避 + 重大风险」，验证分歧标记与缓存刷新机制
    ai_mock = AIAnalyzer(db, client=LLMClient({"provider": "dual", "ollama_url": "http://127.0.0.1:11434", "ollama_model": "qwen3:8b"}))
    ollama_json = json.dumps({
        "decision": "回避", "risk_level": "高", "major_risk": True,
        "major_risk_note": "高位放量滞涨，存在分歧风险",
        "market_env": "大盘震荡分化", "sector_continuity": "板块轮动较快",
        "volume_price_trend": "放量冲高回落", "bull_and_risks": "利好兑现风险",
        "no_chase_condition": "高开超11.42不追", "keep_watching": "谨慎观察",
        "evidence_and_time": "依据2026-12-13收盘数据",
    }, ensure_ascii=False)
    mock_resp = MagicMock()
    mock_resp.status_code = 200
    mock_resp.json.return_value = {"message": {"content": ollama_json}, "prompt_eval_count": 100, "eval_count": 80, "eval_duration": 1_000_000_000}

    with patch("ai.llm_client.requests.post", return_value=mock_resp) as m_post:
        c1 = ai_mock.compare_quant_and_ai([cand], market_regime="震荡", data_source="eastmoney", data_time="2026-12-13 15:00:00")
        assert c1[0]["alignment"] == "分歧(AI偏谨慎)"
        assert c1[0]["major_risk"] is True
        assert c1[0]["quant_score"] == 82.0
        assert not c1[0]["cached"]
        assert m_post.call_count == 1

        # 相同输入命中缓存
        c2 = ai_mock.compare_quant_and_ai([cand], market_regime="震荡", data_source="eastmoney", data_time="2026-12-13 15:00:00")
        assert c2[0]["cached"]
        assert m_post.call_count == 1

        # 行情价格变化后触发重新分析
        cand_changed = dict(cand, close=11.55, pct_chg=6.7)
        c3 = ai_mock.compare_quant_and_ai([cand_changed], market_regime="震荡", data_source="eastmoney", data_time="2026-12-13 15:00:00")
        assert not c3[0]["cached"]
        assert m_post.call_count == 2
