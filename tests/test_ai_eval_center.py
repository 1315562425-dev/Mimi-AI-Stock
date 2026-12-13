"""AI 实战评估中心单元测试：落库幂等、历史缺失标记、样本不足、涨停/停牌排除与三组公平对比。"""
from __future__ import annotations

import json
from unittest.mock import MagicMock, patch

from ai.engine import AIAnalyzer
from ai.llm_client import LLMClient
from backtest.evaluator import StrategyEvaluator
from database.db import Database


def _insert_sig(db: Database, td: str, code: str, name: str, ret1: float, ret3: float, ret5: float,
                entry_valid: int = 1, hit_tp: int = 0, hit_sl: int = 0, susp: int = 0):
    db.execute(
        "INSERT INTO signal_history(trade_date,code,name,sector,rank,score,price,entry_low,entry_high,stop_loss,take_profit,"
        "ret_1d,ret_3d,ret_5d,max_gain_5d,max_dd_5d,hit_tp,hit_sl,suspended_days,entry_valid,track_status) "
        "VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
        (td, code, name, "半导体", 1, 80.0, 10.0, 9.9, 10.2, 9.5, 11.0,
         ret1, ret3, ret5, max(ret1, ret3, ret5, 0.0), min(ret1, ret3, ret5, -1.0),
         hit_tp, hit_sl, susp, entry_valid, "completed"),
    )


def test_ai_eval_db_idempotency_and_elapsed_ms():
    db = Database(":memory:")
    ai = AIAnalyzer(db, client=LLMClient({"provider": "dual", "ollama_url": "http://127.0.0.1:11434", "ollama_model": "qwen3:8b"}))
    cand = {
        "trade_date": "2026-12-10", "code": "000001", "name": "平安银行",
        "score": 82.0, "signal": 1, "close": 10.0, "pct_chg": 3.0,
        "sector": "银行", "entry_low": 9.9, "entry_high": 10.2, "stop_loss": 9.5, "take_profit": 11.0,
    }
    payload = json.dumps({
        "decision": "买入", "risk_level": "低", "major_risk": False, "major_risk_note": "正常",
        "market_env": "偏强", "sector_continuity": "良好", "volume_price_trend": "放量突破",
        "bull_and_risks": "均线多头", "no_chase_condition": "不追高", "keep_watching": "继续观察",
        "evidence_and_time": "2026-12-10",
    }, ensure_ascii=False)
    mock_resp = MagicMock()
    mock_resp.status_code = 200
    mock_resp.json.return_value = {"message": {"content": payload}, "prompt_eval_count": 50, "eval_count": 40}

    with patch("ai.llm_client.requests.post", return_value=mock_resp):
        res1 = ai.compare_quant_and_ai([cand], data_source="sina", data_time="2026-12-10")
        assert len(res1) == 1 and res1[0]["elapsed_ms"] >= 0
        # 重复同日同股写入应幂等（INSERT OR IGNORE 保留首次记录）
        cand_mod = dict(cand, close=12.0)
        ai.compare_quant_and_ai([cand_mod], data_source="sina", data_time="2026-12-10")

    rows = db.query("SELECT * FROM ai_signal_eval WHERE trade_date='2026-12-10' AND code='000001'")
    assert len(rows) == 1
    assert rows[0]["rec_price"] == 10.0
    assert rows[0]["ai_decision"] == "买入"


def test_evaluator_ai_vs_quant_fairness_missing_and_limits():
    db = Database(":memory:")
    # 1. 一致看好且无重大风险 -> AI辅助组 (+5.0% - 0.25% = +4.75%)
    _insert_sig(db, "2026-12-01", "000001", "股票A", 1.0, 3.0, 5.0, entry_valid=1)
    db.execute(
        "INSERT INTO ai_signal_eval(trade_date,code,name,quant_score,quant_signal,rec_price,ai_decision,ai_model,ai_alignment,ai_major_risk) "
        "VALUES('2026-12-01','000001','股票A',80,1,10.0,'买入','ollama:qwen3:8b','一致(偏积极)',0)"
    )

    # 2. 分歧组（AI回避） -> 必须保留在纯量化组与分歧组中，不得被删除 (-2.0% - 0.25% = -2.25%)
    _insert_sig(db, "2026-12-02", "000002", "股票B", -1.0, -1.5, -2.0, entry_valid=1)
    db.execute(
        "INSERT INTO ai_signal_eval(trade_date,code,name,quant_score,quant_signal,rec_price,ai_decision,ai_model,ai_alignment,ai_major_risk) "
        "VALUES('2026-12-02','000002','股票B',75,1,10.0,'回避','ollama:qwen3:8b','分歧(AI偏谨慎)',1)"
    )

    # 3. 历史无AI记录的信号 -> 标记为"无AI历史数据"，进入纯量化组，不事后补造
    _insert_sig(db, "2026-12-03", "000003", "股票C", 0.5, 1.0, 2.0, entry_valid=1)

    # 4. 一字涨停买不进 / 停牌 (entry_valid=0) -> 不得计入三组可买收益统计
    _insert_sig(db, "2026-12-04", "000004", "涨停股", 10.0, 15.0, 20.0, entry_valid=0, susp=1)

    ev = StrategyEvaluator(db).evaluate_ai_vs_quant()
    assert ev["quant_all"]["count"] == 3  # 排除 entry_valid=0
    assert ev["ai_assisted"]["count"] == 1
    assert ev["ai_assisted"]["avg_net_ret"] == 4.75  # 验证扣除了 0.25% 成本
    assert ev["ai_divergent"]["count"] == 1
    assert ev["ai_divergent"]["avg_net_ret"] == -2.25
    assert ev["ai_agreement_rate"] == 50.0
    assert ev["quant_all"]["sample_warning"] == "样本不足，仅供参考"

    details = ev["details"]
    row_c = details[details["code"] == "000003"].iloc[0]
    assert row_c["ai_decision_disp"] == "无AI历史数据"


def test_daily_picks_strict_llm_cache_and_offline_guard():
    db = Database(":memory:")
    pick = {
        "trade_date": "2026-12-11", "code": "600933", "name": "爱柯迪",
        "score": 82.5, "price": 16.43, "pct_chg": 6.0,
        "sector": "汽车", "entry_low": 16.27, "entry_high": 16.76, "stop_loss": 15.28, "tp1": 18.73,
    }

    # 1. Ollama 离线时 strict_llm=True 必须显示「AI暂不可用」，不冒充大模型，不写入假记录
    ai_off = AIAnalyzer(db, client=LLMClient({"provider": "dual", "ollama_url": "http://127.0.0.1:19999", "ollama_model": "qwen3:8b", "timeout": 1}))
    res_off = ai_off.compare_quant_and_ai([pick], data_source="sina", data_time="2026-12-11", strict_llm=True)
    assert len(res_off) == 1
    assert not res_off[0]["ai_available"]
    assert res_off[0]["ai_decision"] == "AI暂不可用"
    assert res_off[0]["quant_score"] == 82.5 and res_off[0]["stop_loss"] == 15.28
    assert db.query("SELECT * FROM ai_signal_eval") == []

    # 2. Ollama 在线时真实调用并落库 ai_signal_eval；二次调用命中缓存且不重复调用/落库
    ai_on = AIAnalyzer(db, client=LLMClient({"provider": "dual", "ollama_url": "http://127.0.0.1:11434", "ollama_model": "qwen3:8b"}))
    payload = json.dumps({
        "decision": "观望", "risk_level": "中", "major_risk": False, "major_risk_note": "短线涨幅偏大注意回踩",
        "market_env": "震荡", "sector_continuity": "一般", "volume_price_trend": "放量上涨",
        "bull_and_risks": "量价配合但短期偏离均线", "no_chase_condition": "高开超16.76不追", "keep_watching": "谨慎观察",
        "evidence_and_time": "2026-12-11",
    }, ensure_ascii=False)
    mock_resp = MagicMock()
    mock_resp.status_code = 200
    mock_resp.json.return_value = {"message": {"content": payload}, "prompt_eval_count": 60, "eval_count": 50}

    with patch("ai.llm_client.requests.post", return_value=mock_resp) as m_post:
        r1 = ai_on.compare_quant_and_ai([pick], data_source="sina", data_time="2026-12-11", strict_llm=True)
        assert r1[0]["ai_available"] and r1[0]["model_name"] == "ollama:qwen3:8b" and not r1[0]["cached"]
        assert m_post.call_count == 1

        # 再次调用应直接命中 ai_signal_eval 缓存，不再调用 Ollama
        r2 = ai_on.compare_quant_and_ai([pick], data_source="sina", data_time="2026-12-11", strict_llm=True)
        assert r2[0]["ai_available"] and r2[0]["cached"]
        assert m_post.call_count == 1

    assert len(db.query("SELECT * FROM ai_signal_eval WHERE trade_date='2026-12-11' AND code='600933'")) == 1
