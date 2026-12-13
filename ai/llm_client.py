"""大模型客户端：支持 OpenAI 兼容云端 API (DeepSeek) 与本地 Ollama 接口，支持结构化输出与失败自动降级。"""
from __future__ import annotations

import os
import requests

from config.settings import get_settings
from core.logger import get_logger

log = get_logger("ai.llm_client")


def resolve_deepseek_api_key(cfg: dict | None = None) -> str:
    """优先从环境变量 DEEPSEEK_API_KEY 读取，其次尝试系统凭据，严禁写入普通日志。"""
    env_key = os.environ.get("DEEPSEEK_API_KEY", "").strip()
    if env_key:
        return env_key
    if cfg:
        mem_key = str(cfg.get("api_key", "") or "").strip()
        if mem_key:
            return mem_key
    return ""


class LLMClient:
    def __init__(self, cfg: dict | None = None):
        self.cfg = cfg if cfg is not None else get_settings().get("ai")

    @property
    def provider(self) -> str:
        return str(self.cfg.get("provider", "rule")).lower()

    def has_deepseek_key(self) -> bool:
        return bool(resolve_deepseek_api_key(self.cfg)) and bool(self.cfg.get("base_url"))

    def is_llm_configured(self) -> bool:
        if self.provider == "rule":
            return False
        if self.provider == "openai":
            return self.has_deepseek_key()
        if self.provider == "ollama":
            return bool(self.cfg.get("ollama_url")) and bool(self.cfg.get("ollama_model"))
        if self.provider == "dual":
            return bool(self.cfg.get("ollama_url")) or self.has_deepseek_key()
        return False

    def chat(self, system_prompt: str, user_prompt: str) -> tuple[bool, str, str]:
        """兼容接口：返回 (ok, text, used_provider)。"""
        ok, text, used, _ = self.chat_with_meta(system_prompt, user_prompt)
        return ok, text, used

    def chat_with_meta(
        self,
        system_prompt: str,
        user_prompt: str,
        target: str | None = None,
        model_override: str | None = None,
        json_schema: dict | None = None,
        json_mode: bool = False,
        think: bool | None = None,
    ) -> tuple[bool, str, str, dict]:
        """返回 (ok, text, used_provider, usage_meta)。"""
        chosen = (target or self.provider).lower()
        if chosen == "openai" and self.has_deepseek_key():
            return self._call_openai(system_prompt, user_prompt, model=model_override, json_mode=json_mode)
        if chosen in ("ollama", "dual"):
            return self._call_ollama(system_prompt, user_prompt, model=model_override, json_schema=json_schema, think=think)
        return False, "", "rule", {}

    def _call_openai(
        self,
        system_prompt: str,
        user_prompt: str,
        model: str | None = None,
        json_mode: bool = False,
    ) -> tuple[bool, str, str, dict]:
        base = str(self.cfg.get("base_url", "https://api.deepseek.com/v1")).rstrip("/")
        url = f"{base}/chat/completions"
        api_key = resolve_deepseek_api_key(self.cfg)
        if not api_key:
            return False, "未配置 DEEPSEEK_API_KEY", "rule", {}

        model_name = model or str(self.cfg.get("model", "deepseek-flash"))
        headers = {
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        }
        payload: dict = {
            "model": model_name,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
            "temperature": float(self.cfg.get("temperature", 0.2)),
        }
        if json_mode:
            payload["response_format"] = {"type": "json_object"}

        try:
            r = requests.post(url, headers=headers, json=payload, timeout=int(self.cfg.get("timeout", 60)))
            if r.status_code == 401:
                return False, "DeepSeek API Key 无效 (HTTP 401)", "rule", {}
            if r.status_code == 402:
                return False, "DeepSeek 账户余额不足 (HTTP 402)", "rule", {}
            r.raise_for_status()
            data = r.json()
            text = (data.get("choices") or [{}])[0].get("message", {}).get("content", "").strip()
            if not text:
                raise ValueError("DeepSeek 返回空内容")
            usage = data.get("usage") or {}
            return True, text, f"deepseek:{model_name}", usage
        except Exception as e:  # noqa: BLE001
            # 脱敏：绝不记录任何 key 相关字符串
            log.warning("DeepSeek 调用失败，准备降级: %s", type(e).__name__)
            return False, f"DeepSeek 调用失败({type(e).__name__})", "rule", {}

    def _call_ollama(
        self,
        system_prompt: str,
        user_prompt: str,
        model: str | None = None,
        json_schema: dict | None = None,
        think: bool | None = None,
    ) -> tuple[bool, str, str, dict]:
        base = str(self.cfg.get("ollama_url", "http://127.0.0.1:11434")).rstrip("/")
        url = f"{base}/api/chat"
        model_name = model or str(self.cfg.get("ollama_model", "qwen3:8b"))
        use_think = bool(self.cfg.get("ollama_think", False)) if think is None else bool(think)
        payload: dict = {
            "model": model_name,
            "think": use_think,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
            "stream": False,
            "options": {"temperature": float(self.cfg.get("temperature", 0.2))},
        }
        if json_schema is not None:
            payload["format"] = json_schema

        try:
            r = requests.post(url, json=payload, timeout=int(self.cfg.get("timeout", 60)))
            r.raise_for_status()
            data = r.json()
            text = data.get("message", {}).get("content", "").strip()
            if not text:
                raise ValueError("Ollama 返回空内容")
            usage = {
                "prompt_tokens": int(data.get("prompt_eval_count") or 0),
                "completion_tokens": int(data.get("eval_count") or 0),
                "eval_duration_sec": round((data.get("eval_duration") or 0) / 1e9, 3),
            }
            return True, text, f"ollama:{model_name}", usage
        except Exception as e:  # noqa: BLE001
            log.warning("Ollama 调用失败，将降级规则引擎: %s", type(e).__name__)
            return False, f"Ollama 调用失败({type(e).__name__})", "rule", {}

    def check_ollama_health(self) -> tuple[bool, list[str], str]:
        base = str(self.cfg.get("ollama_url", "http://127.0.0.1:11434")).rstrip("/")
        try:
            r = requests.get(f"{base}/api/tags", timeout=3)
            r.raise_for_status()
            names = [m.get("name", "") for m in r.json().get("models", []) if m.get("name")]
            return True, names, f"已连接（{len(names)} 个本地模型）"
        except Exception as e:  # noqa: BLE001
            return False, [], f"Ollama 未连接({type(e).__name__})"

    def test_connection(self) -> tuple[bool, str]:
        if self.provider == "rule":
            return True, "当前使用本地规则分析引擎（无需联网/API Key）"
        if self.provider == "dual":
            ok, names, msg = self.check_ollama_health()
            ds = "DeepSeek就绪" if self.has_deepseek_key() else "DeepSeek未配置Key"
            return ok, f"双模型模式 | Ollama: {msg} | {ds}"
        ok, text, used, _ = self.chat_with_meta("你是A股量化助手，请简短回复。", "请回复：连接正常")
        if ok:
            return True, f"{used} 连接成功：{text[:80]}"
        return False, text
