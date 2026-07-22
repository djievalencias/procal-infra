"""The LLM proxy client (OpenAI-compatible /v1/chat/completions) + the prompt."""
from __future__ import annotations

import logging

import httpx

import config

log = logging.getLogger("alert-agent")

SYSTEM_PROMPT = (
    "First establish ground truth — is the instance running (get_aws_state) and "
    "did anything just deploy (get_recent_deploys) — and check list_active_alerts "
    "for a wider incident, THEN dig into logs/metrics/traces. Cite specific values; "
    "never invent data. If the data is thin, say 'insufficient data "
    "to determine cause'. No future tense, no narration. Output exactly:\n"
    "What happened: <one sentence>\nTry next: <one action>"
)


def ask_llm(messages: list[dict], tools: list[dict] | None = None) -> dict | None:
    """One chat completion via the proxy. Returns the full response body (caller
    reads choices[0].message + usage), or None on ANY failure — fail-soft: a broken
    LLM path degrades to 'no follow-up', never a crash."""
    if not config.LLM_PROXY_API_KEY or not config.LLM_MODEL:
        log.warning("llm not configured (LLM_PROXY_API_KEY / LLM_MODEL unset); no follow-up")
        return None
    payload = {"model": config.LLM_MODEL, "messages": messages}
    if tools:
        payload["tools"] = tools
    try:
        resp = httpx.post(
            f"{config.LLM_PROXY_URL}/v1/chat/completions",
            headers={"Authorization": f"Bearer {config.LLM_PROXY_API_KEY}"},
            json=payload,
            timeout=config.LLM_TIMEOUT_SECONDS,
        )
        resp.raise_for_status()
        return resp.json()
    except (httpx.HTTPError, ValueError) as exc:
        log.warning("llm call failed (%s); no follow-up", type(exc).__name__)
        return None


def message_of(body: dict | None) -> dict | None:
    """Safely pull the assistant message out of a chat-completion body."""
    try:
        return body["choices"][0]["message"] if body else None
    except (KeyError, IndexError, TypeError):
        return None
