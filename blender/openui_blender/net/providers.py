"""Provider presets for OpenAI-compatible chat endpoints (no bpy; also used by the tests).

A preset fixes base URL, model, `max_tokens` and extra request-body fields. API key lookup order:
explicit setting -> OPENUI_API_KEY -> the preset's own variable (NEBIUS_API_KEY, OPENAI_API_KEY).

Why `max_tokens` is 12000: reasoning models spend thousands of hidden tokens before the first
visible one, and a small limit can end the reply empty. The Nebius presets also switch the
reasoning off (`chat_template_kwargs.thinking = false`), which cuts time-to-first-widget from
10-50 s to about 1.5 s. Keys are never stored here.
"""
from __future__ import annotations

import os
from typing import Any, NamedTuple

from .llm_client import LLMClient


class Provider(NamedTuple):
    id: str
    label: str
    base_url: str
    model: str
    max_tokens: int
    extra_body: dict
    key_env: str


NEBIUS_URL = "https://api.tokenfactory.nebius.com/v1"
_NO_THINKING = {"chat_template_kwargs": {"thinking": False}}

PRESETS: tuple[Provider, ...] = (
    Provider("nebius_flash", "Nebius (DeepSeek V4.1 Flash, fast)", NEBIUS_URL,
             "deepseek-ai/DeepSeek-V4.1-Flash-1017-fast", 12000, _NO_THINKING, "NEBIUS_API_KEY"),
    Provider("nebius_pro", "Nebius (DeepSeek V4 Pro)", NEBIUS_URL,
             "deepseek-ai/DeepSeek-V4-Pro-0813", 12000, _NO_THINKING, "NEBIUS_API_KEY"),
    Provider("openai", "OpenAI", "https://api.openai.com/v1", "gpt-4o-mini", 12000, {}, "OPENAI_API_KEY"),
    Provider("custom", "Custom", "", "", 0, {}, ""),
)
DEFAULT_ID = "nebius_flash"


def get(provider_id: str) -> Provider:
    for p in PRESETS:
        if p.id == provider_id:
            return p
    return PRESETS[-1]  # unknown id: Custom


def resolve_api_key(explicit: str = "", provider_id: str = "") -> str:
    """explicit -> OPENUI_API_KEY -> the preset's variable. Empty string when none is set."""
    if explicit:
        return explicit
    k = os.environ.get("OPENUI_API_KEY", "")
    if k:
        return k
    env = get(provider_id).key_env
    return os.environ.get(env, "") if env else ""


def make_client(provider_id: str, endpoint: str = "", model: str = "", api_key: str = "") -> LLMClient:
    """An LLMClient for the preset. `endpoint` / `model` are only used by Custom."""
    p = get(provider_id)
    custom = p.id == "custom"
    c = LLMClient()
    c.base_url = (endpoint if custom else p.base_url) or c.base_url
    c.model = (model if custom else p.model) or "gpt-4o-mini"
    if p.max_tokens > 0:
        c.max_tokens = p.max_tokens
    c.extra_body = _copy(p.extra_body)
    c.api_key = resolve_api_key(api_key, provider_id)
    return c


def _copy(d: dict) -> dict:
    out: dict[str, Any] = {}
    for k, v in d.items():
        out[k] = _copy(v) if isinstance(v, dict) else v
    return out
