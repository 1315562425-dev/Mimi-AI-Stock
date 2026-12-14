"""Windows 电脑版 2.0：六策略、安心买入、市场环境与三大模型可切换联合投研（12种场景）完整测试。"""
from __future__ import annotations

import json
import pandas as pd

from ai.joint_research import JointResearchOrchestrator, MultiModelManager, SecureKeyStore
from database.db import Database
from strategies.quant_v2_pipeline import (
    ExperimentalScorerV2,
    FiveLayerFunnel,
    MarketEnvironmentAnalyzer,
    SafeBuyResearchEngine,
    SixStrategyEngine,
)


def _mock_ctx() -> dict:
    return {
        "code": "600519",
        "name": "贵州茅台",
        "trade_date": "2026-04-02",
        "price": 1520.0,
        "pct_chg": 2.1,
        "amount": 5.2e9,
        "data_source": "腾讯不复权",
        "data_timestamp": "2026-04-02 15:00:00",
        "quant_score": 84.5,
        "quant_conclusion": "正式精选",
        "market_env": "强势市场",
        "sector": "白酒",
        "indicators": {"ma5": 1500, "ma20": 1470, "vol_ratio5": 1.6},
        "trade_plan": {
            "entry_low": 1505.0, "entry_high": 1535.0,
            "breakout_price": 1540.0, "pullback_price": 1505.0,
            "stop_loss": 1450.0, "take_profit": 1660.0, "take_profit_2": 1730.0,
            "reward_risk": 2.0, "suggested_qty": 100, "invalid_condition": "跌破1450",
        },
        "announcements": "未获取",
        "fund_flow": "未获取",
    }


def _make_mgr(db: Database, fail_providers: set[str] | None = None, major_risk_on: str | None = None) -> tuple[MultiModelManager, list[str]]:
    fail_providers = fail_providers or set()
    called: list[str] = []
    ks = SecureKeyStore()
    for p in ("openai", "gemini", "deepseek"):
        ks.save_key(p, f"test-key-{p}-123456")

    def _transport(url: str, method: str, headers: dict, payload: dict, timeout: float):
        if "generativelanguage.googleapis.com" in url:
            prov = "gemini"
        elif "api.deepseek.com" in url:
            prov = "deepseek"
        else:
            prov = "openai"
        called.append(prov)

        if prov in fail_providers:
            return 503, {"error": f"{prov} service unavailable"}

        body = {
            "bull_logic": [f"{prov} 看多逻辑"],
            "bear_challenges": [f"{prov} 反方质疑"],
            "major_risk_found": (prov == major_risk_on),
            "final_verdict": "可以考虑买入" if prov != major_risk_on else "暂停买入",
            "worth_buying_now": (prov != major_risk_on),
        }
        txt = json.dumps(body, ensure_ascii=False)
        if prov == "gemini":
            return 200, {
                "candidates": [{"content": {"parts": [{"text": txt}]}}],
                "usageMetadata": {"promptTokenCount": 50, "candidatesTokenCount": 30, "totalTokenCount": 80},
            }
        return 200, {
            "model": payload.get("model"),
            "choices": [{"message": {"content": txt}}],
            "usage": {"prompt_tokens": 60, "completion_tokens": 40, "total_tokens": 100},
        }

    return MultiModelManager(db=db, keystore=ks, transport=_transport), called


def test_default_config_deepseek_pro_only(tmp_path):
    db = Database(tmp_path / "mimi.db")
    mgr = MultiModelManager(db=db)
    cfg = mgr.load_config()
    assert cfg["providers"]["deepseek"]["enabled"] is True
    assert cfg["providers"]["deepseek"]["model_id"] == "deepseek-v4-pro"
    assert cfg["providers"]["openai"]["enabled"] is False
    assert cfg["providers"]["gemini"]["enabled"] is False


def test_single_model_modes_deepseek_gpt_gemini(tmp_path):
    for only_p in ("deepseek", "openai", "gemini"):
        db = Database(tmp_path / f"{only_p}.db")
        mgr, called = _make_mgr(db)
        for p in ("openai", "gemini", "deepseek"):
            mgr.set_provider_enabled(p, p == only_p)
        orch = JointResearchOrchestrator(db, mgr)
        rep = orch.research_stock(_mock_ctx(), force_refresh=True)
        assert "单模型完整研究" in rep["research_mode"]
        assert rep["active_models"] == [only_p]
        assert called == [only_p, only_p, only_p]  # 独立研究 + 反方自我审查 + 修正裁决
        assert "14_bear_logic" in rep and "28_final_verdict" in rep


def test_two_model_combinations(tmp_path):
    combos = [("openai", "deepseek"), ("openai", "gemini"), ("gemini", "deepseek")]
    for p1, p2 in combos:
        db = Database(tmp_path / f"{p1}_{p2}.db")
        mgr, called = _make_mgr(db)
        for p in ("openai", "gemini", "deepseek"):
            mgr.set_provider_enabled(p, p in (p1, p2))
        orch = JointResearchOrchestrator(db, mgr)
        rep = orch.research_stock(_mock_ctx(), force_refresh=True)
        assert "双模型联合研究" in rep["research_mode"]
        assert set(rep["active_models"]) == {p1, p2}
        assert "28_final_verdict" in rep


def test_three_models_all_on_and_major_risk_veto(tmp_path):
    db = Database(tmp_path / "all3.db")
    # 即使只有一个模型(gemini)发现重大风险，也不能简单少数服从多数
    mgr, called = _make_mgr(db, major_risk_on="gemini")
    for p in ("openai", "gemini", "deepseek"):
        mgr.set_provider_enabled(p, True)
    orch = JointResearchOrchestrator(db, mgr)
    rep = orch.research_stock(_mock_ctx(), force_refresh=True)
    assert "三模型联合独立研究" in rep["research_mode"]
    assert rep["judge_model"] == "openai"
    assert rep["17_worth_buying_now"] is False
    assert "暂停买入" in rep["final_verdict"]


def test_all_models_off_returns_pure_quant(tmp_path):
    db = Database(tmp_path / "off.db")
    mgr, called = _make_mgr(db)
    for p in ("openai", "gemini", "deepseek"):
        mgr.set_provider_enabled(p, False)
    orch = JointResearchOrchestrator(db, mgr)
    rep = orch.research_stock(_mock_ctx(), force_refresh=True)
    assert rep["ai_enabled"] is False
    assert called == []


def test_single_fail_partial_fail_and_mid_run_toggle(tmp_path):
    # 1. 单模型失败
    db1 = Database(tmp_path / "fail1.db")
    mgr1, _ = _make_mgr(db1, fail_providers={"deepseek"})
    orch1 = JointResearchOrchestrator(db1, mgr1)
    rep1 = orch1.research_stock(_mock_ctx(), force_refresh=True)
    assert rep1.get("incomplete") is True
    assert "deepseek" in rep1["failed_models"]

    # 2. 多模型部分失败（允许降级并明确标注）
    db2 = Database(tmp_path / "fail_part.db")
    mgr2, _ = _make_mgr(db2, fail_providers={"gemini"})
    for p in ("openai", "gemini", "deepseek"):
        mgr2.set_provider_enabled(p, True)
    orch2 = JointResearchOrchestrator(db2, mgr2)
    rep2 = orch2.research_stock(_mock_ctx(), force_refresh=True)
    assert "双模型联合研究" in rep2["research_mode"]
    assert "降级" in rep2["research_mode"]
    assert "gemini" in rep2["failed_models"]

    # 3. 中途开关变更
    db3 = Database(tmp_path / "mid.db")
    mgr3, _ = _make_mgr(db3)
    for p in ("openai", "gemini", "deepseek"):
        mgr3.set_provider_enabled(p, True)
    orch3 = JointResearchOrchestrator(db3, mgr3)
    rep3 = orch3.research_stock(_mock_ctx(), force_refresh=True, mid_run_check=lambda: ["deepseek"])
    assert rep3.get("incomplete") is True


def test_quant_v2_six_strategies_safe_buy_funnel_and_market_env(tmp_path):
    db = Database(tmp_path / "quant.db")
    row = pd.Series({
        "close": 20.0, "high": 20.4, "low": 19.6, "open": 19.7,
        "pct_chg": 2.5, "amount": 4e8, "vol_ratio5": 1.6, "turnover": 4.5,
        "ma5": 19.6, "ma10": 19.2, "ma20": 18.8, "ma60": 17.5, "high20_prev": 19.8,
    })
    hits = SixStrategyEngine.evaluate_row(row, sector_rank=2, sector_pct=1.0)
    assert len(hits) >= 2

    exp = ExperimentalScorerV2.score(row, sector_rank=2, rs_20d=6.0)
    assert 0 <= exp["exp_score"] <= 100

    safe = SafeBuyResearchEngine.assess(
        code="000001", name="平安银行", row=row,
        trade_plan={"entry_low": 19.8, "entry_high": 20.4, "stop_loss": 19.0, "take_profit": 22.0, "reward_risk": 2.0},
        sector_rank=2, rs_diff_pct=2.0,
    )
    assert safe.rating in ("S", "A")
    assert safe.can_buy is True

    # 即使高分，若存在重大风险也必须暂停买入
    safe_risky = SafeBuyResearchEngine.assess(
        code="000001", name="平安银行", row=row,
        trade_plan={"entry_low": 19.8, "entry_high": 20.4, "stop_loss": 19.0, "take_profit": 22.0, "reward_risk": 2.0},
        has_major_risk=True, major_risk_note="大股东拟减持",
    )
    assert safe_risky.can_buy is False
    assert safe_risky.rating == "C"

    counts = FiveLayerFunnel.record_funnel(
        db, "2026-04-02", 5000,
        [{"code": "000001", "name": "平安银行", "score": 82, "strategy_names": ["放量突破"], "reasons": "突破"}],
        [{"code": "000001"}], [{"code": "000001"}],
    )
    assert counts["layer5_formal"] == 1

    env = MarketEnvironmentAnalyzer.evaluate(
        indices=[{"code": "000001", "name": "上证", "price": 3100, "pct_chg": -2.2, "amount": 3e11}],
        hot_sectors=[], spot_df=None,
    )
    assert env.limit_up_count is None  # 无全市场样本时不虚构涨停数
    assert env.regime_label in ("弱势市场", "高风险市场")
