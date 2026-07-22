"""All configuration in one place: env-driven settings + the runtime secret fetch.

Other modules must read mutable values via attribute access (config.LLM_PROXY_API_KEY),
NOT `from config import ...` — a from-import copies the value at import time, so the
secrets loaded later by load_secrets() would never be seen.
"""
from __future__ import annotations

import json
import logging
import os

log = logging.getLogger("alert-agent")

# --- receiver ---------------------------------------------------------------------
LISTEN_HOST = os.environ.get("ALERT_AGENT_HOST", "127.0.0.1")  # localhost-only = the security model
LISTEN_PORT = int(os.environ.get("ALERT_AGENT_PORT", "9099"))
COOLDOWN_SECONDS = int(os.environ.get("ALERT_AGENT_COOLDOWN", "300"))  # 5 min per groupKey

# --- LLM proxy / MCP --------------------------------------------------------------
LLM_PROXY_URL = os.environ.get("LLM_PROXY_URL", "https://llm.devopsinstitute.id")
LLM_MODEL = os.environ.get("LLM_MODEL", "")  # from proxy discovery; empty = LLM disabled (fail-soft)
LLM_TIMEOUT_SECONDS = int(os.environ.get("ALERT_AGENT_LLM_TIMEOUT", "30"))
AWS_REGION = os.environ.get("AWS_REGION", "ap-southeast-3")
MCP_URL = os.environ.get("MCP_URL", "http://localhost:8088/mcp")  # streamable HTTP

# Tool-loop caps (all three, no exceptions — a crash-looping model can't run away).
MAX_TOOL_ITERS = int(os.environ.get("ALERT_AGENT_MAX_ITERS", "5"))
TOKEN_BUDGET = int(os.environ.get("ALERT_AGENT_TOKEN_BUDGET", "8000"))
TOOL_TIMEOUT_SECONDS = int(os.environ.get("ALERT_AGENT_TOOL_TIMEOUT", "30"))
# Cap each tool result before it enters the conversation. Fat results (50 loki
# lines ≈ 6k tokens) get RE-SENT in every later round's prompt — the drill that
# spent 21.6k against an 8k budget was mostly this. Chars, not tokens: cheap proxy.
TOOL_RESULT_MAX_CHARS = int(os.environ.get("ALERT_AGENT_TOOL_RESULT_MAX_CHARS", "4000"))

# --- secrets (never touch disk) ----------------------------------------------------
# The unit passes only the secret NAME; load_secrets() pulls the values into memory
# at startup. Direct env vars are the local-dev fallback when no name is set.
SECRET_NAME = os.environ.get("ALERT_AGENT_SECRET_NAME", "")
LLM_PROXY_API_KEY = os.environ.get("LLM_PROXY_API_KEY", "")      # secret key: llm_proxy_api_key
DISCORD_WEBHOOK_URL = os.environ.get("DISCORD_WEBHOOK_URL", "")  # secret key: discord_webhook_url


def load_secrets() -> None:
    """Fetch credentials from Secrets Manager by NAME. No-op without a name (local
    dev). Fail-soft: a fetch failure logs and leaves the env fallbacks in place."""
    global LLM_PROXY_API_KEY, DISCORD_WEBHOOK_URL
    if not SECRET_NAME:
        log.info("no ALERT_AGENT_SECRET_NAME set; using direct env vars (local dev)")
        return
    try:
        import boto3  # lazy: local runs/tests without boto3 still import this module

        raw = boto3.client("secretsmanager", region_name=AWS_REGION) \
            .get_secret_value(SecretId=SECRET_NAME)["SecretString"]
        data = json.loads(raw)
        LLM_PROXY_API_KEY = data.get("llm_proxy_api_key", LLM_PROXY_API_KEY)
        DISCORD_WEBHOOK_URL = data.get("discord_webhook_url", DISCORD_WEBHOOK_URL)
        log.info("loaded credentials from Secrets Manager (%s)", SECRET_NAME)
    except Exception:  # noqa: BLE001 — never crash on a secret fetch; degrade to no follow-up
        log.warning("could not load secret %s; follow-ups disabled until fixed",
                    SECRET_NAME, exc_info=True)
