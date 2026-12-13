"""双模型路由引擎（Ollama 本地主力 + DeepSeek 云端按需）：缓存、限额、计费、Schema校验与自动降级。"""
from __future__ import annotations

import hashlib
import json
import time
from datetime import datetime, timezone

from ai.llm_client import LLMClient
from config.settings import get_settings
from core.logger import get_logger
from database.db import Database

log = get_logger("ai.router")

# 统一结构化输出 Schema
STOCK_ANALYSIS_SCHEMA: dict = {
    "type": "object",
    "properties": {
        "decision": {"type": "string", "enum": ["买入", "观望", "回避"]},
        "risk_level": {"type": "string", "enum": ["低", "中", "高"]},
        "summary": {"type": "string"},
        "key_drivers": {"type": "array", "items": {"type": "string"}},
        "risk_points": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["decision", "risk_level", "summary", "key_drivers", "risk_points"],
    "additionalProperties": False,
}

TEXT_SUMMARY_SCHEMA: dict = {
    "type": "object",
    "properties": {
        "summary": {"type": "string"},
        "risk_points": {"type": "array", "items": {"type": "string"}},
        "action_hint": {"type": "string"},
    },
    "required": ["summary", "risk_points", "action_hint"],
    "additionalProperties": False,
}

CANDIDATE_COMPARE_SCHEMA: dict = {
    "type": "object",
    "properties": {
        "decision": {"type": "string", "enum": ["买入", "观望", "回避"]},
        "risk_level": {"type": "string", "enum": ["低", "中", "高"]},
        "major_risk": {"type": "boolean"},
        "major_risk_note": {"type": "string"},
        "market_env": {"type": "string"},
        "sector_continuity": {"type": "string"},
        "volume_price_trend": {"type": "string"},
        "bull_and_risks": {"type": "string"},
        "no_chase_condition": {"type": "string"},
        "keep_watching": {"type": "string", "enum": ["继续观察", "谨慎观察", "放弃观察"]},
        "evidence_and_time": {"type": "string"},
    },
    "required": [
        "decision", "risk_level", "major_risk", "major_risk_note",
        "market_env", "sector_continuity", "volume_price_trend",
        "bull_and_risks", "no_chase_condition", "keep_watching", "evidence_and_time",
    ],
    "additionalProperties": False,
}

# DeepSeek 官方 deepseek-flash 价格 (USD / 1M tokens)
DEEPSEEK_PRICING_USD_PER_1M = {
    "deepseek-flash": {
        "peak": {"hit": 0.006, "miss": 0.30, "out": 1.20},
        "off_peak": {"hit": 0.003, "miss": 0.15, "out": 0.60},
    },
    "deepseek-v4-pro": {
        "peak": {"hit": 0.044, "miss": 1.32, "out": 3.96},
        "off_peak": {"hit": 0.022, "miss": 0.66, "out": 1.98},
    },
}

OLLAMA_DEFAULT_TASKS = {"stock_explain", "holding_diag", "sector_explain", "daily_review", "market_summary"}
DEEPSEEK_DEMAND_TASKS = {"announcement_analysis", "news_risk", "second_opinion", "manual_deep"}


def is_deepseek_peak_utc(now_utc: datetime | None = None) -> bool:
    """DeepSeek 高峰时段：周一至周五 UTC 01:00-04:00 与 06:00-10:00。"""
    dt = now_utc or datetime.now(timezone.utc)
    if dt.weekday() >= 5:
        return False
    hm = dt.hour * 60 + dt.minute
    return (60 <= hm < 240) or (360 <= hm < 600)


def estimate_deepseek_cost_rmb(
    usage: dict,
    model: str = "deepseek-flash",
    usd_to_rmb: float = 7.2,
    now_utc: datetime | None = None,
) -> float:
    prices = DEEPSEEK_PRICING_USD_PER_1M.get(model, DEEPSEEK_PRICING_USD_PER_1M["deepseek-flash"])
    tier = prices["peak"] if is_deepseek_peak_utc(now_utc) else prices["off_peak"]

    prompt_toks = int(usage.get("prompt_tokens") or 0)
    hit_toks = int(usage.get("prompt_cache_hit_tokens") or 0)
    miss_toks = max(0, prompt_toks - hit_toks)
    out_toks = int(usage.get("completion_tokens") or 0)

    usd = (hit_toks * tier["hit"] + miss_toks * tier["miss"] + out_toks * tier["out"]) / 1_000_000.0
    return round(usd * float(usd_to_rmb), 6)


def validate_structured_json(raw_text: str, schema: dict) -> tuple[bool, dict | None, str]:
    """严格本地 JSON Schema 校验：拒绝空内容、截断、缺字段、类型错误与非法枚举。"""
    if not raw_text or not raw_text.strip():
        return False, None, "模型返回空内容"
    txt = raw_text.strip()
    if txt.startswith("```"):
        txt = txt.strip("`")
        if txt.lower().startswith("json"):
            txt = txt[4:].strip()
    try:
        obj = json.loads(txt)
    except Exception as e:
        return False, None, f"JSON 解析失败: {e}"

    if not isinstance(obj, dict):
        return False, None, "JSON 根节点必须为对象"

    props = schema.get("properties", {})
    for req_key in schema.get("required", []):
        if req_key not in obj:
            return False, None, f"缺少必填字段: {req_key}"

    for key, spec in props.items():
        if key not in obj:
            continue
        val = obj[key]
        expected_type = spec.get("type")
        if expected_type == "string":
            if not isinstance(val, str) or not val.strip():
                return False, None, f"字段 {key} 必须为非空字符串"
            if "enum" in spec and val not in spec["enum"]:
                return False, None, f"字段 {key} 值 {val} 不在允许枚举 {spec['enum']}"
        elif expected_type == "boolean":
            if not isinstance(val, bool):
                return False, None, f"字段 {key} 必须为布尔值"
        elif expected_type == "array":
            if not isinstance(val, list) or not all(isinstance(x, str) for x in val):
                return False, None, f"字段 {key} 必须为字符串数组"

    return True, obj, ""


class AIModelRouter:
    """统一双模型路由：Ollama 优先，DeepSeek 按需+限额+计费，缓存复用，三级降级。"""

    def __init__(self, db: Database, client: LLMClient | None = None, cfg: dict | None = None):
        self.db = db
        self.cfg = cfg if cfg is not None else get_settings().get("ai")
        self.client = client or LLMClient(self.cfg)

    def _today_key(self, now: datetime | None = None) -> str:
        d = (now or datetime.now()).strftime("%Y-%m-%d")
        return f"ai_budget_{d}"

    def get_today_usage(self, now: datetime | None = None) -> dict:
        raw = self.db.get_kv(self._today_key(now))
        if raw:
            try:
                return json.loads(raw)
            except Exception:
                pass
        return {"auto_calls": 0, "manual_calls": 0, "cost_rmb": 0.0, "tokens_in": 0, "tokens_out": 0}

    def _record_deepseek_usage(self, usage: dict, is_manual: bool, model: str, now: datetime | None = None) -> dict:
        stat = self.get_today_usage(now)
        if is_manual:
            stat["manual_calls"] = int(stat.get("manual_calls", 0)) + 1
        else:
            stat["auto_calls"] = int(stat.get("auto_calls", 0)) + 1
        cost = estimate_deepseek_cost_rmb(
            usage,
            model=model,
            usd_to_rmb=float(self.cfg.get("usd_to_rmb", 7.2)),
        )
        stat["cost_rmb"] = round(float(stat.get("cost_rmb", 0.0)) + cost, 6)
        stat["tokens_in"] = int(stat.get("tokens_in", 0)) + int(usage.get("prompt_tokens") or 0)
        stat["tokens_out"] = int(stat.get("tokens_out", 0)) + int(usage.get("completion_tokens") or 0)
        self.db.set_kv(self._today_key(now), json.dumps(stat, ensure_ascii=False))
        return stat

    def can_call_deepseek(self, is_manual: bool = False, now: datetime | None = None) -> tuple[bool, str]:
        if not self.client.has_deepseek_key():
            return False, "未配置 DEEPSEEK_API_KEY"
        if not is_manual and not bool(self.cfg.get("deepseek_enabled", False)):
            return False, "DeepSeek 自动调用默认关闭"

        stat = self.get_today_usage(now)
        budget_rmb = float(self.cfg.get("deepseek_daily_budget_rmb", 0.50))
        if float(stat.get("cost_rmb", 0.0)) >= budget_rmb:
            return False, f"已达每日费用上限 ¥{budget_rmb:.2f}"

        if not is_manual:
            limit = int(self.cfg.get("deepseek_daily_auto_limit", 5))
            if int(stat.get("auto_calls", 0)) >= limit:
                return False, f"已达每日自动调用上限 {limit} 次"
        return True, ""

    @staticmethod
    def make_cache_key(task_type: str, subject_id: str, payload: dict) -> str:
        digest = hashlib.sha256(json.dumps(payload, sort_keys=True, ensure_ascii=False).encode("utf-8")).hexdigest()[:16]
        return f"ai_cache_{task_type}_{subject_id}_{digest}"

    def route(
        self,
        task_type: str,
        subject_id: str,
        system_prompt: str,
        facts: dict,
        schema: dict,
        is_manual: bool = False,
        use_cache: bool = True,
    ) -> dict:
        """执行路由：缓存 -> (DeepSeek 若适用) -> Ollama -> 降级规则。"""
        if self.client.provider == "rule":
            return {"ok": False, "provider": "rule", "data": None, "cached": False, "elapsed_ms": 0, "reason": "当前设置为纯规则模式"}

        cache_key = self.make_cache_key(task_type, subject_id, facts)
        if use_cache:
            cached_raw = self.db.get_kv(cache_key)
            if cached_raw:
                try:
                    cached_obj = json.loads(cached_raw)
                    cached_obj["cached"] = True
                    cached_obj["elapsed_ms"] = 0
                    return cached_obj
                except Exception:
                    pass

        user_prompt = json.dumps(facts, ensure_ascii=False, indent=2)
        errors: list[str] = []
        t0 = time.perf_counter()

        # 1. 若任务属于 DeepSeek 专项或人工触发 DeepSeek，尝试 DeepSeek
        if task_type in DEEPSEEK_DEMAND_TASKS or (is_manual and bool(self.cfg.get("deepseek_enabled", False))):
            allowed, why = self.can_call_deepseek(is_manual=is_manual)
            if allowed:
                ds_model = str(self.cfg.get("model", "deepseek-flash"))
                ok, text, used, usage = self.client.chat_with_meta(
                    system_prompt + "\n必须仅输出合法 JSON 对象。",
                    user_prompt,
                    target="openai",
                    model_override=ds_model,
                    json_mode=True,
                )
                if ok:
                    self._record_deepseek_usage(usage, is_manual=is_manual, model=ds_model)
                    valid, parsed, err = validate_structured_json(text, schema)
                    if valid:
                        elapsed_ms = int((time.perf_counter() - t0) * 1000)
                        res = {"ok": True, "provider": used, "data": parsed, "cached": False, "elapsed_ms": elapsed_ms, "reason": ""}
                        self.db.set_kv(cache_key, json.dumps(res, ensure_ascii=False))
                        return res
                    errors.append(f"DeepSeek Schema校验失败({err})")
                else:
                    errors.append(text)
            else:
                errors.append(f"跳过DeepSeek({why})")

        # 2. Ollama 主力 / 降级
        if self.client.provider in ("dual", "ollama"):
            ok, text, used, usage = self.client.chat_with_meta(
                system_prompt,
                user_prompt,
                target="ollama",
                json_schema=schema,
                think=bool(self.cfg.get("ollama_think", False)),
            )
            if ok:
                valid, parsed, err = validate_structured_json(text, schema)
                if valid:
                    elapsed_ms = int((time.perf_counter() - t0) * 1000)
                    res = {"ok": True, "provider": used, "data": parsed, "cached": False, "elapsed_ms": elapsed_ms, "reason": " | ".join(errors)}
                    self.db.set_kv(cache_key, json.dumps(res, ensure_ascii=False))
                    return res
                errors.append(f"Ollama Schema校验失败({err})")
            else:
                errors.append(text)

        elapsed_ms = int((time.perf_counter() - t0) * 1000)
        return {"ok": False, "provider": "rule", "data": None, "cached": False, "elapsed_ms": elapsed_ms, "reason": " | ".join(errors)}
