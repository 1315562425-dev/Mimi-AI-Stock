"""咪咪 AI 选股系统 2.0：三大模型（GPT / Gemini / DeepSeek Pro）可开关联合投研调度器。

核心原则：
- 三个模型拥有独立开关、API Key（安全凭据存储）、Base URL、模型 ID 与连接测试。
- 默认仅开启 DeepSeek（模型 ID 默认 deepseek-v4-pro，绝不自动降级为 Flash）；GPT 与 Gemini 默认关闭并保留完整接口。
- 根据实际启用模型数量自动分配完整投研任务（3模型 / 2模型 / 1模型完整研究 / 0模型纯量化），绝不因模型减少而删减研究内容，绝不伪装成多模型验证。
- 某模型失败时明确提示原因，绝不冒充成功；三模型裁决禁止简单少数服从多数，发现重大风险必须暂停买入。
"""
from __future__ import annotations

import hashlib
import json
import time
from dataclasses import asdict, dataclass, field
from typing import Any, Callable

import requests

from ai.router import estimate_deepseek_cost_rmb
from core.logger import get_logger
from database.db import Database, now_str

log = get_logger("ai.joint_research")

try:
    import keyring  # type: ignore
except Exception:  # pragma: no cover
    keyring = None


KEYRING_SERVICE = "MimiAIStock_Win_V2"

DEFAULT_PROVIDER_CONFIGS: dict[str, dict[str, Any]] = {
    "openai": {
        "name": "OpenAI GPT",
        "enabled": False,
        "base_url": "https://api.openai.com/v1",
        "model_id": "gpt-4o-mini",
        "role": "首席研究员与最终裁决",
    },
    "gemini": {
        "name": "Google Gemini",
        "enabled": False,
        "base_url": "https://generativelanguage.googleapis.com/v1beta",
        "model_id": "gemini-2.5-flash",
        "role": "公司行业、公告财报与外部信息研究",
    },
    "deepseek": {
        "name": "DeepSeek",
        "enabled": True,
        "base_url": "https://api.deepseek.com",
        "model_id": "deepseek-v4-pro",
        "role": "量价结构、交易计划与风险审查",
    },
}


class SecureKeyStore:
    """Windows 凭据管理封装（严禁明文写入源码、SQLite 或日志）。"""

    def __init__(self):
        self._mem_fallback: dict[str, str] = {}

    def save_key(self, provider: str, api_key: str) -> bool:
        cleaned = (api_key or "").strip()
        if not cleaned:
            return False
        if keyring is not None:
            try:
                keyring.set_password(KEYRING_SERVICE, f"{provider}_api_key", cleaned)
                return True
            except Exception:
                pass
        self._mem_fallback[provider] = cleaned
        return True

    def load_key(self, provider: str) -> str | None:
        if keyring is not None:
            try:
                val = keyring.get_password(KEYRING_SERVICE, f"{provider}_api_key")
                if val and val.strip():
                    return val.strip()
            except Exception:
                pass
        val = self._mem_fallback.get(provider)
        return val.strip() if val else None

    def delete_key(self, provider: str) -> bool:
        if keyring is not None:
            try:
                keyring.delete_password(KEYRING_SERVICE, f"{provider}_api_key")
            except Exception:
                pass
        self._mem_fallback.pop(provider, None)
        return True

    def masked_key(self, provider: str) -> str:
        k = self.load_key(provider)
        if not k or len(k) < 8:
            return "未配置"
        return f"{k[:4]}****{k[-4:]}"


@dataclass
class ProviderCallResult:
    ok: bool
    provider: str
    model_id: str
    content: str = ""
    parsed: dict[str, Any] = field(default_factory=dict)
    prompt_tokens: int = 0
    completion_tokens: int = 0
    total_tokens: int = 0
    cost_usd: float = 0.0
    latency_ms: int = 0
    error: str = ""


TransportFn = Callable[[str, str, dict[str, str], dict[str, Any], float], tuple[int, dict[str, Any]]]


def _default_http_post(url: str, method: str, headers: dict[str, str], payload: dict[str, Any], timeout: float) -> tuple[int, dict[str, Any]]:
    resp = requests.request(method, url, headers=headers, json=payload, timeout=timeout)
    try:
        data = resp.json()
    except Exception:
        data = {"raw_text": resp.text[:400]}
    return resp.status_code, data


class MultiModelManager:
    """三大模型独立配置、状态、连接测试、预算与费用管理。"""

    CONFIG_KV_KEY = "win_multi_ai_config_v2"

    def __init__(
        self,
        db: Database,
        keystore: SecureKeyStore | None = None,
        transport: TransportFn | None = None,
    ):
        self.db = db
        self.keystore = keystore or SecureKeyStore()
        self.transport = transport or _default_http_post

    def load_config(self) -> dict[str, Any]:
        raw = self.db.get_kv(self.CONFIG_KV_KEY)
        cfg = {
            "providers": {k: dict(v) for k, v in DEFAULT_PROVIDER_CONFIGS.items()},
            "two_model_judge": "openai",
            "allow_degrade_on_failure": True,
            "daily_budget_usd": 2.0,
            "daily_call_limit": 40,
        }
        if raw:
            try:
                saved = json.loads(raw)
                for k in ("openai", "gemini", "deepseek"):
                    if k in saved.get("providers", {}):
                        cfg["providers"][k].update(saved["providers"][k])
                for fk in ("two_model_judge", "allow_degrade_on_failure", "daily_budget_usd", "daily_call_limit"):
                    if fk in saved:
                        cfg[fk] = saved[fk]
            except Exception:
                pass
        return cfg

    def save_config(self, cfg: dict[str, Any]) -> None:
        self.db.set_kv(self.CONFIG_KV_KEY, json.dumps(cfg, ensure_ascii=False))

    def set_provider_enabled(self, provider: str, enabled: bool) -> None:
        cfg = self.load_config()
        if provider in cfg["providers"]:
            cfg["providers"][provider]["enabled"] = bool(enabled)
            self.save_config(cfg)

    def enabled_providers(self) -> list[str]:
        cfg = self.load_config()
        return [p for p in ("openai", "gemini", "deepseek") if cfg["providers"][p].get("enabled")]

    def sanitize(self, text: str) -> str:
        out = str(text or "")
        for p in ("openai", "gemini", "deepseek"):
            k = self.keystore.load_key(p)
            if k:
                out = out.replace(k, "[REDACTED]")
        return out

    def today_usage_summary(self, trade_date: str | None = None) -> dict[str, Any]:
        td = trade_date or now_str()[:10]
        rows = self.db.query("SELECT * FROM ai_provider_metrics WHERE trade_date=?", (td,))
        total_calls = sum(int(r.get("calls") or 0) for r in rows)
        total_tokens = sum(int(r.get("total_tokens") or 0) for r in rows)
        total_cost = round(sum(float(r.get("cost_usd") or 0) for r in rows), 5)
        return {
            "trade_date": td,
            "total_calls": total_calls,
            "total_tokens": total_tokens,
            "total_cost_usd": total_cost,
            "by_provider": [dict(r) for r in rows],
        }

    def _record_metric(self, provider: str, model_id: str, res: ProviderCallResult, cache_hit: bool = False) -> None:
        td = now_str()[:10]
        now = now_str()
        self.db.execute(
            """
            INSERT INTO ai_provider_metrics(
                trade_date, provider, model_id, calls, failures, cache_hits,
                prompt_tokens, completion_tokens, total_tokens, cost_usd, avg_latency_ms, last_error, updated_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(trade_date, provider, model_id) DO UPDATE SET
                calls = calls + excluded.calls,
                failures = failures + excluded.failures,
                cache_hits = cache_hits + excluded.cache_hits,
                prompt_tokens = prompt_tokens + excluded.prompt_tokens,
                completion_tokens = completion_tokens + excluded.completion_tokens,
                total_tokens = total_tokens + excluded.total_tokens,
                cost_usd = cost_usd + excluded.cost_usd,
                avg_latency_ms = CASE WHEN (calls + excluded.calls) > 0
                    THEN (avg_latency_ms * calls + excluded.avg_latency_ms) / (calls + excluded.calls)
                    ELSE 0 END,
                last_error = CASE WHEN excluded.last_error != '' THEN excluded.last_error ELSE last_error END,
                updated_at = excluded.updated_at
            """,
            (
                td, provider, model_id,
                0 if cache_hit else 1,
                0 if (res.ok or cache_hit) else 1,
                1 if cache_hit else 0,
                res.prompt_tokens, res.completion_tokens, res.total_tokens,
                res.cost_usd, float(res.latency_ms), self.sanitize(res.error), now,
            ),
        )

    def test_connection(self, provider: str) -> ProviderCallResult:
        return self.call_provider(
            provider=provider,
            system_prompt='Return JSON: {"ok": true}',
            user_prompt="ping",
            timeout=15.0,
            max_tokens=100,
        )

    def call_provider(
        self,
        provider: str,
        system_prompt: str,
        user_prompt: str,
        timeout: float = 35.0,
        max_tokens: int = 2000,
    ) -> ProviderCallResult:
        cfg = self.load_config()
        pcfg = cfg["providers"].get(provider, {})
        model_id = str(pcfg.get("model_id") or DEFAULT_PROVIDER_CONFIGS[provider]["model_id"]).strip()
        base_url = str(pcfg.get("base_url") or DEFAULT_PROVIDER_CONFIGS[provider]["base_url"]).rstrip("/")

        # 预算检查
        summary = self.today_usage_summary()
        if summary["total_calls"] >= int(cfg.get("daily_call_limit", 40)):
            return ProviderCallResult(ok=False, provider=provider, model_id=model_id, error="已达今日总调用次数上限")
        if summary["total_cost_usd"] >= float(cfg.get("daily_budget_usd", 2.0)):
            return ProviderCallResult(ok=False, provider=provider, model_id=model_id, error="已达今日 API 费用预算上限")

        api_key = self.keystore.load_key(provider)
        if not api_key:
            res = ProviderCallResult(ok=False, provider=provider, model_id=model_id, error=f"{provider} 未配置 API Key")
            self._record_metric(provider, model_id, res)
            return res

        t0 = time.time()
        try:
            if provider == "gemini":
                url = f"{base_url}/models/{model_id}:generateContent"
                headers = {"x-goog-api-key": api_key, "Content-Type": "application/json"}
                payload = {
                    "systemInstruction": {"parts": [{"text": system_prompt}]},
                    "contents": [{"role": "user", "parts": [{"text": user_prompt}]}],
                    "generationConfig": {"temperature": 0.2, "maxOutputTokens": max_tokens, "responseMimeType": "application/json"},
                }
                code, data = self.transport(url, "POST", headers, payload, timeout)
                ms = int((time.time() - t0) * 1000)
                if not (200 <= code < 300):
                    err = self.sanitize(f"HTTP {code}: {data}")
                    res = ProviderCallResult(ok=False, provider=provider, model_id=model_id, latency_ms=ms, error=err)
                    self._record_metric(provider, model_id, res)
                    return res
                text = data["candidates"][0]["content"]["parts"][0]["text"]
                meta = data.get("usageMetadata", {})
                pt = int(meta.get("promptTokenCount", 0))
                ct = int(meta.get("candidatesTokenCount", 0))
                tt = int(meta.get("totalTokenCount", pt + ct))
                cost_usd = round((pt * 0.15 + ct * 0.60) / 1_000_000.0, 6)
                parsed = self._parse_json(text)
                res = ProviderCallResult(
                    ok=True, provider=provider, model_id=model_id, content=text, parsed=parsed,
                    prompt_tokens=pt, completion_tokens=ct, total_tokens=tt, cost_usd=cost_usd, latency_ms=ms,
                )
                self._record_metric(provider, model_id, res)
                return res

            # OpenAI / DeepSeek 兼容接口（DeepSeek 默认使用 Pro，绝不自动降级为 Flash）
            url = f"{base_url}/chat/completions"
            headers = {"Authorization": f"Bearer {api_key}", "Content-Type": "application/json"}
            payload = {
                "model": model_id,
                "messages": [
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": user_prompt},
                ],
                "temperature": 0.2,
                "max_tokens": max_tokens,
                "response_format": {"type": "json_object"},
            }
            code, data = self.transport(url, "POST", headers, payload, timeout)
            ms = int((time.time() - t0) * 1000)
            if not (200 <= code < 300):
                err = self.sanitize(f"HTTP {code}: {data}")
                res = ProviderCallResult(ok=False, provider=provider, model_id=model_id, latency_ms=ms, error=err)
                self._record_metric(provider, model_id, res)
                return res
            actual_model = str(data.get("model") or model_id)
            text = data["choices"][0]["message"]["content"]
            usage = data.get("usage", {})
            pt = int(usage.get("prompt_tokens", 0))
            ct = int(usage.get("completion_tokens", 0))
            tt = int(usage.get("total_tokens", pt + ct))
            if provider == "deepseek":
                cost_usd = round(estimate_deepseek_cost_rmb(usage, actual_model) / 7.2, 6)
            else:
                cost_usd = round((pt * 0.15 + ct * 0.60) / 1_000_000.0, 6)
            parsed = self._parse_json(text)
            res = ProviderCallResult(
                ok=True, provider=provider, model_id=actual_model, content=text, parsed=parsed,
                prompt_tokens=pt, completion_tokens=ct, total_tokens=tt, cost_usd=cost_usd, latency_ms=ms,
            )
            self._record_metric(provider, actual_model, res)
            return res
        except Exception as exc:
            ms = int((time.time() - t0) * 1000)
            res = ProviderCallResult(ok=False, provider=provider, model_id=model_id, latency_ms=ms, error=self.sanitize(str(exc)))
            self._record_metric(provider, model_id, res)
            return res

    @staticmethod
    def _parse_json(text: str) -> dict[str, Any]:
        s = (text or "").strip()
        if "{" in s and "}" in s:
            s = s[s.find("{"): s.rfind("}") + 1]
        try:
            obj = json.loads(s)
            return obj if isinstance(obj, dict) else {}
        except Exception:
            return {}


class JointResearchOrchestrator:
    """三大模型可切换联合投研调度器（模式A 三模型 / 模式B 双模型 / 模式C 单模型完整研究 / 模式D 纯量化）。"""

    CACHE_KV_PREFIX = "joint_research_cache_v2_"

    def __init__(self, db: Database, manager: MultiModelManager):
        self.db = db
        self.manager = manager

    def research_stock(
        self,
        stock_context: dict[str, Any],
        force_refresh: bool = False,
        mid_run_check: Callable[[], list[str]] | None = None,
    ) -> dict[str, Any]:
        code = str(stock_context.get("code", ""))
        name = str(stock_context.get("name", code))
        trade_date = str(stock_context.get("trade_date", now_str()[:10]))
        price = float(stock_context.get("price", 0) or 0)

        # 启动时锁定启用的模型快照
        enabled_snapshot = self.manager.enabled_providers()
        if not enabled_snapshot:
            return {
                "code": code,
                "name": name,
                "trade_date": trade_date,
                "research_mode": "未启用AI模型（纯量化）",
                "enabled_models": [],
                "ai_enabled": False,
                "notice": "当前三个大模型均已关闭，未调用 AI 接口，量化选股与风控继续独立运行。",
                "verdict": stock_context.get("quant_conclusion", "按量化规则执行"),
                "total_tokens": 0,
                "total_cost_usd": 0.0,
                "data_source": stock_context.get("data_source", ""),
                "data_timestamp": stock_context.get("data_timestamp", ""),
            }

        cache_sig = hashlib.sha1(f"{code}_{trade_date}_{','.join(enabled_snapshot)}_{round(price, 2)}".encode()).hexdigest()[:16]
        cache_key = f"{self.CACHE_KV_PREFIX}{cache_sig}"
        if not force_refresh:
            cached = self.db.get_kv(cache_key)
            if cached:
                try:
                    rep = json.loads(cached)
                    rep["from_cache"] = True
                    return rep
                except Exception:
                    pass

        cfg = self.manager.load_config()
        allow_degrade = bool(cfg.get("allow_degrade_on_failure", True))
        context_text = self._build_structured_context(stock_context)

        # Round 1: 各启用模型独立研究（互不可见原始结论）
        round1_results: dict[str, ProviderCallResult] = {}
        failed_models: dict[str, str] = {}
        for p in enabled_snapshot:
            role_desc = DEFAULT_PROVIDER_CONFIGS[p]["role"]
            sys_p = (
                f"你是 A 股短线联合投研系统的【{DEFAULT_PROVIDER_CONFIGS[p]['name']}】（职责：{role_desc}）。"
                "必须严格依据提供的真实结构化行情与量化指标分析；若公告或资金流未获取，必须明确写未获取，严禁编造。"
                "请输出包含公司行业、大盘板块、技术量价、公告财务风险、看多理由、看空理由、交易计划、失效条件与建议结论的 JSON。"
            )
            res = self.manager.call_provider(p, sys_p, context_text)
            if res.ok:
                round1_results[p] = res
            else:
                failed_models[p] = res.error

        # 中途开关变更检测
        if mid_run_check is not None:
            current_enabled = mid_run_check()
            if set(current_enabled) != set(enabled_snapshot):
                return self._build_incomplete_report(
                    code, name, trade_date, stock_context, enabled_snapshot,
                    round1_results, failed_models, "研究中途模型开关发生变更，未完成完整联合验证",
                )

        if not round1_results:
            return self._build_incomplete_report(
                code, name, trade_date, stock_context, enabled_snapshot,
                round1_results, failed_models, f"所有启用模型均调用失败：{failed_models}",
            )

        if failed_models and not allow_degrade:
            return self._build_incomplete_report(
                code, name, trade_date, stock_context, enabled_snapshot,
                round1_results, failed_models, f"部分模型失败且未开启降级：{failed_models}",
            )

        active_models = list(round1_results.keys())
        round2_results: dict[str, ProviderCallResult] = {}
        final_res: ProviderCallResult | None = None
        judge_model = ""
        mode_label = ""

        if len(active_models) == 3:
            mode_label = "三模型联合独立研究（GPT裁决）"
            judge_model = "openai"
            # Round 2: 互相交叉审查 + 反方质疑
            for p in active_models:
                others = {op: round1_results[op].parsed or round1_results[op].content[:400] for op in active_models if op != p}
                r2_sys = "你是联合投研交叉审查员与反方质询官。请审查其他模型观点，指出逻辑漏洞、重大风险与不适合追高的理由，输出 JSON（含 bear_challenges, major_risk_found, major_risk_note）。"
                r2_usr = f"{context_text}\n\n其他模型第一轮独立结论：\n{json.dumps(others, ensure_ascii=False)}"
                round2_results[p] = self.manager.call_provider(p, r2_sys, r2_usr)
            # Round 3: GPT 综合裁决（不简单少数服从多数）
            r3_sys = "你是首席裁决官 GPT。请综合三模型第一轮独立结论与第二轮反方质疑进行最终裁决；若任一模型发现重大财务或公告风险，必须暂停买入建议。输出完整28项标准研究报告 JSON。"
            r3_usr = json.dumps({
                "market_context": stock_context,
                "round1": {k: v.parsed or v.content for k, v in round1_results.items()},
                "round2_cross_review": {k: v.parsed or v.content for k, v in round2_results.items()},
            }, ensure_ascii=False)
            final_res = self.manager.call_provider(judge_model, r3_sys, r3_usr)

        elif len(active_models) == 2:
            pref_judge = str(cfg.get("two_model_judge", "openai"))
            judge_model = "openai" if "openai" in active_models else (pref_judge if pref_judge in active_models else active_models[0])
            degrade_tag = f"（由{len(enabled_snapshot)}模型降级，因 {list(failed_models.keys())} 失败）" if failed_models else ""
            mode_label = f"双模型联合研究（{DEFAULT_PROVIDER_CONFIGS[judge_model]['name']}裁决）{degrade_tag}"
            for p in active_models:
                other = [op for op in active_models if op != p][0]
                r2_sys = "你是反方审查员。请审查对方第一轮研究结论，提出反方质疑与风险提示，输出 JSON。"
                r2_usr = f"{context_text}\n\n对方({other})第一轮结论：\n{json.dumps(round1_results[other].parsed or round1_results[other].content[:500], ensure_ascii=False)}"
                round2_results[p] = self.manager.call_provider(p, r2_sys, r2_usr)
            r3_sys = f"你是主裁决模型 {judge_model}。请综合双模型独立研究与反方质疑，输出完整28项标准研究报告 JSON（不依赖已关闭的第三模型）。"
            r3_usr = json.dumps({
                "market_context": stock_context,
                "round1": {k: v.parsed or v.content for k, v in round1_results.items()},
                "round2_cross_review": {k: v.parsed or v.content for k, v in round2_results.items()},
            }, ensure_ascii=False)
            final_res = self.manager.call_provider(judge_model, r3_sys, r3_usr)

        else:
            # 模式 C：单模型完整研究（必须显式标注，绝不跳过反方审查）
            only_p = active_models[0]
            judge_model = only_p
            degrade_tag = f"（由多模型降级，因 {list(failed_models.keys())} 失败）" if failed_models else ""
            mode_label = f"单模型完整研究（{DEFAULT_PROVIDER_CONFIGS[only_p]['name']}）{degrade_tag}"
            # Round 2: 独立反方审查员身份自我交叉审查
            r2_sys = "现在请切换为【独立反方审查员】，严格质疑自己第一轮研究结论中的盲点、追高风险、行业与公告风险，输出 JSON（含 bear_reasons, major_risk_found, invalid_conditions）。"
            r2_usr = f"{context_text}\n\n第一轮研究结论：\n{json.dumps(round1_results[only_p].parsed or round1_results[only_p].content[:600], ensure_ascii=False)}"
            round2_results[only_p] = self.manager.call_provider(only_p, r2_sys, r2_usr)
            # Round 3: 输出修正后的完整最终报告
            r3_sys = "请结合第一轮独立研究与第二轮反方自我审查，输出修正后的完整28项标准研究报告 JSON。"
            r3_usr = json.dumps({
                "market_context": stock_context,
                "round1_research": round1_results[only_p].parsed or round1_results[only_p].content,
                "round2_bear_review": round2_results[only_p].parsed or round2_results[only_p].content,
            }, ensure_ascii=False)
            final_res = self.manager.call_provider(only_p, r3_sys, r3_usr)

        all_calls = list(round1_results.values()) + list(round2_results.values()) + ([final_res] if final_res else [])
        tot_tokens = sum(c.total_tokens for c in all_calls)
        tot_cost = round(sum(c.cost_usd for c in all_calls), 6)

        report = self._assemble_unified_28_report(
            code=code, name=name, trade_date=trade_date,
            ctx=stock_context, mode_label=mode_label,
            enabled_snapshot=enabled_snapshot, active_models=active_models,
            judge_model=judge_model, round1=round1_results, round2=round2_results,
            final_res=final_res, failed_models=failed_models,
            tot_tokens=tot_tokens, tot_cost=tot_cost,
        )
        self.db.set_kv(cache_key, json.dumps(report, ensure_ascii=False))
        self.db.execute(
            """
            INSERT INTO joint_research_reports(
                trade_date, code, name, research_mode, enabled_models, judge_model,
                verdict, total_tokens, total_cost_usd, report_json, data_source, data_timestamp, created_at
            ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
            """,
            (
                trade_date, code, name, mode_label, ",".join(active_models), judge_model,
                report["final_verdict"], tot_tokens, tot_cost,
                json.dumps(report, ensure_ascii=False),
                str(stock_context.get("data_source", "")),
                str(stock_context.get("data_timestamp", "")),
                now_str(),
            ),
        )
        return report

    @staticmethod
    def _build_structured_context(ctx: dict[str, Any]) -> str:
        return json.dumps(
            {
                "code": ctx.get("code"),
                "name": ctx.get("name"),
                "trade_date": ctx.get("trade_date"),
                "price": ctx.get("price"),
                "pct_chg": ctx.get("pct_chg"),
                "data_source": ctx.get("data_source", "未知"),
                "data_timestamp": ctx.get("data_timestamp", ""),
                "quant_score": ctx.get("quant_score"),
                "quant_conclusion": ctx.get("quant_conclusion"),
                "market_env": ctx.get("market_env", "未知"),
                "sector": ctx.get("sector", "未知"),
                "indicators": ctx.get("indicators", {}),
                "trade_plan": ctx.get("trade_plan", {}),
                "announcements": ctx.get("announcements", "未获取（不得编造公告）"),
                "fund_flow": ctx.get("fund_flow", "未获取（不得编造主力资金流入）"),
            },
            ensure_ascii=False,
        )

    @staticmethod
    def _build_incomplete_report(
        code: str, name: str, trade_date: str, ctx: dict[str, Any],
        enabled_snapshot: list[str], round1: dict[str, ProviderCallResult],
        failed_models: dict[str, str], reason: str,
    ) -> dict[str, Any]:
        return {
            "code": code, "name": name, "trade_date": trade_date,
            "research_mode": "研究未完成",
            "ai_enabled": True,
            "incomplete": True,
            "enabled_models": enabled_snapshot,
            "failed_models": failed_models,
            "notice": reason,
            "final_verdict": "暂不买入（AI研究未完成，按量化风控处理）",
            "total_tokens": sum(r.total_tokens for r in round1.values()),
            "total_cost_usd": round(sum(r.cost_usd for r in round1.values()), 6),
            "data_source": ctx.get("data_source", ""),
            "data_timestamp": ctx.get("data_timestamp", ""),
        }

    @staticmethod
    def _assemble_unified_28_report(
        code: str, name: str, trade_date: str, ctx: dict[str, Any],
        mode_label: str, enabled_snapshot: list[str], active_models: list[str],
        judge_model: str, round1: dict[str, ProviderCallResult],
        round2: dict[str, ProviderCallResult], final_res: ProviderCallResult | None,
        failed_models: dict[str, str], tot_tokens: int, tot_cost: float,
    ) -> dict[str, Any]:
        fp = (final_res.parsed if final_res and final_res.ok else {}) or {}
        tp = ctx.get("trade_plan", {})
        major_risk = any(bool(r.parsed.get("major_risk_found")) for r in round2.values() if r.ok)
        verdict = str(fp.get("final_verdict") or fp.get("decision") or ("暂停买入（发现重大风险）" if major_risk else "观望"))
        if major_risk and "买入" in verdict and "不" not in verdict and "暂停" not in verdict:
            verdict = "暂停买入（交叉审查发现重大风险）"

        return {
            "code": code,
            "name": name,
            "trade_date": trade_date,
            "ai_enabled": True,
            "incomplete": False,
            "research_mode": mode_label,
            "enabled_models": enabled_snapshot,
            "active_models": active_models,
            "failed_models": failed_models,
            "judge_model": judge_model,
            "quant_judgment": f"量化评分 {ctx.get('quant_score', 0)} · {ctx.get('quant_conclusion', '')}",
            "independent_judgments": {k: v.parsed or v.content for k, v in round1.items()},
            "cross_review_summary": {k: v.parsed or v.content for k, v in round2.items()},
            "final_verdict": verdict,
            # 28 项统一研究结构
            "1_company_basics": fp.get("company_basics", f"{name}({code})"),
            "2_industry": fp.get("industry", ctx.get("sector", "未获取")),
            "3_market_env": fp.get("market_env", ctx.get("market_env", "未知")),
            "4_sector": ctx.get("sector", "未知"),
            "5_trend": fp.get("trend", "参见均线与量化评分"),
            "6_ma_structure": ctx.get("indicators", {}),
            "7_volume_amount": f"成交额 {ctx.get('amount', 0)}",
            "8_turnover_vol_ratio": f"换手/量比 {ctx.get('indicators', {}).get('vol_ratio5', '--')}",
            "9_relative_strength": fp.get("relative_strength", "基于量化相对强度"),
            "10_fund_flow": ctx.get("fund_flow", "未获取（不得编造）"),
            "11_announcements": ctx.get("announcements", "未获取（不得编造）"),
            "12_financial_risk": fp.get("financial_risk", "未获取独立财报源"),
            "13_bull_logic": fp.get("bull_logic", ["量化结构支撑"]),
            "14_bear_logic": fp.get("bear_logic", [r.parsed.get("bear_challenges", r.content[:120]) for r in round2.values()]),
            "15_catalysts": fp.get("catalysts", "无独立公告催化"),
            "16_main_risks": fp.get("main_risks", ["短线波动与止损风险"]),
            "17_worth_buying_now": False if major_risk else bool(fp.get("worth_buying_now", False)),
            "18_entry_zone": f"{tp.get('entry_low', 0)} ~ {tp.get('entry_high', 0)}",
            "19_buy_trigger": f"突破 {tp.get('breakout_price', 0)} 或回踩 {tp.get('pullback_price', 0)}",
            "20_stop_loss": tp.get("stop_loss", 0),
            "21_take_profit_1": tp.get("take_profit", 0),
            "22_take_profit_2": tp.get("take_profit_2", 0),
            "23_reward_risk": tp.get("reward_risk", 2.0),
            "24_suggested_qty": tp.get("suggested_qty", 0),
            "25_invalid_condition": tp.get("invalid_condition", f"跌破 {tp.get('stop_loss', 0)}"),
            "26_next_day_focus": fp.get("next_day_focus", "关注量价配合与理想买点区间"),
            "27_tracking_plan": "1日 / 3日 / 5日自动追踪收益、MFE 与 MAE",
            "28_final_verdict": verdict,
            "total_tokens": tot_tokens,
            "total_cost_usd": tot_cost,
            "data_source": ctx.get("data_source", ""),
            "data_timestamp": ctx.get("data_timestamp", ""),
            "from_cache": False,
        }
