"""大模型客户端：支持 OpenAI 兼容云端 API 与本地 Ollama 接口，失败时自动降级并记录错误。"""
from __future__ import annotations

import requests

from config.settings import get_settings
from core.logger import get_logger

log = get_logger("ai.llm_client")


class LLMClient:
    def __init__(self, cfg: dict | None = None):
        self.cfg = cfg or get_settings().get("ai")

    @property
    def provider(self) -> str:
        return str(self.cfg.get("provider", "rule")).lower()

    def is_llm_configured(self) -> bool:
        if self.provider == "openai":
            return bool(self.cfg.get("api_key")) and bool(self.cfg.get("base_url"))
        if self.provider == "ollama":
            return bool(self.cfg.get("ollama_url")) and bool(self.cfg.get("ollama_model"))
        return False

    def chat(self, system_prompt: str, user_prompt: str) -> tuple[bool, str, str]:
        """返回 (ok, text, used_provider)。"""
        if self.provider == "openai" and self.cfg.get("api_key"):
            return self._call_openai(system_prompt, user_prompt)
        if self.provider == "ollama":
            return self._call_ollama(system_prompt, user_prompt)
        return False, "", "rule"

    def _call_openai(self, system_prompt: str, user_prompt: str) -> tuple[bool, str, str]:
        base = str(self.cfg.get("base_url", "")).rstrip("/")
        url = f"{base}/chat/completions"
        headers = {
            "Authorization": f"Bearer {self.cfg.get('api_key', '')}",
            "Content-Type": "application/json",
        }
        payload = {
            "model": self.cfg.get("model", "deepseek-chat"),
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
            "temperature": float(self.cfg.get("temperature", 0.3)),
        }
        try:
            r = requests.post(url, headers=headers, json=payload, timeout=int(self.cfg.get("timeout", 60)))
            r.raise_for_status()
            data = r.json()
            text = data["choices"][0]["message"]["content"].strip()
            return True, text, f"openai:{payload['model']}"
        except Exception as e:  # noqa: BLE001
            log.warning("云端 LLM 调用失败，将回退本地规则引擎: %s", e)
            return False, f"云端模型调用失败({e})", "rule"

    def _call_ollama(self, system_prompt: str, user_prompt: str) -> tuple[bool, str, str]:
        base = str(self.cfg.get("ollama_url", "http://127.0.0.1:11434")).rstrip("/")
        url = f"{base}/api/chat"
        payload = {
            "model": self.cfg.get("ollama_model", "qwen2.5:7b"),
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
            "stream": False,
            "options": {"temperature": float(self.cfg.get("temperature", 0.3))},
        }
        try:
            r = requests.post(url, json=payload, timeout=int(self.cfg.get("timeout", 60)))
            r.raise_for_status()
            data = r.json()
            text = data.get("message", {}).get("content", "").strip()
            if not text:
                raise ValueError("Ollama 返回空内容")
            return True, text, f"ollama:{payload['model']}"
        except Exception as e:  # noqa: BLE001
            log.warning("Ollama 调用失败，将回退本地规则引擎: %s", e)
            return False, f"Ollama 调用失败({e})", "rule"

    def test_connection(self) -> tuple[bool, str]:
        if self.provider == "rule":
            return True, "当前使用本地规则分析引擎（无需联网/API Key）"
        ok, text, used = self.chat("你是A股量化助手，请简短回复。", "请回复：连接正常")
        if ok:
            return True, f"{used} 连接成功：{text[:80]}"
        return False, text
