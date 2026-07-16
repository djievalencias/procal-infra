#!/usr/bin/env python3
"""alert-agent — turns a firing Grafana alert into an AI "likely cause" follow-up in Discord.

STATUS: receiver + guardrails + a single LLM completion (via the OpenAI-compatible
proxy) + runtime secret fetch are done. Still TODO (marked in _process): the MCP
tool-loop so the model can query Loki/Mimir before concluding, and Discord delivery.

THE ONE PRINCIPLE (do not violate): the primary alert is delivered by Grafana
itself, independently of this service. We only ever ADD a follow-up. Therefore:
  1. Respond 200 to Grafana IMMEDIATELY (before any slow work) so Grafana never
     retries and never blocks on us.
  2. Do all slow/fallible work (guardrails, LLM, Discord) in a BACKGROUND thread.
  3. Every failure degrades to "no follow-up", never "no alert" and never a crash
     loop. Wrap the whole background path so an exception can't take the box down.
"""
from __future__ import annotations

import asyncio
import json
import logging
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import httpx

# --- config (env-driven; the ansible role renders these — day 3) -----------------
LISTEN_HOST = os.environ.get("ALERT_AGENT_HOST", "127.0.0.1")  # localhost-only = the security model
LISTEN_PORT = int(os.environ.get("ALERT_AGENT_PORT", "9099"))
COOLDOWN_SECONDS = int(os.environ.get("ALERT_AGENT_COOLDOWN", "300"))  # 5 min per groupKey

# Non-secret config comes from the env (systemd Environment= lines in the unit).
LLM_PROXY_URL = os.environ.get("LLM_PROXY_URL", "https://llm.devopsinstitute.id")
LLM_MODEL = os.environ.get("LLM_MODEL", "")  # id from proxy discovery (Step 1); Haiku-class. Not secret.
LLM_TIMEOUT_SECONDS = int(os.environ.get("ALERT_AGENT_LLM_TIMEOUT", "30"))
AWS_REGION = os.environ.get("AWS_REGION", "ap-southeast-3")
MCP_URL = os.environ.get("MCP_URL", "http://localhost:8088/mcp")  # Person A's server (streamable HTTP)

# SECRETS never touch disk: the unit passes only the secret NAME (non-sensitive) via
# Environment=ALERT_AGENT_SECRET_NAME=group5-procal-ai-sm; _load_secrets() fetches the
# values from Secrets Manager into memory at startup (needs the secret_read IAM on the
# box). Direct env vars are a local-dev fallback when no secret name is set.
SECRET_NAME = os.environ.get("ALERT_AGENT_SECRET_NAME", "")
LLM_PROXY_API_KEY = os.environ.get("LLM_PROXY_API_KEY", "")   # secret key: llm_proxy_api_key
DISCORD_WEBHOOK_URL = os.environ.get("DISCORD_WEBHOOK_URL", "")  # secret key: discord_webhook_url

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
log = logging.getLogger("alert-agent")


def _load_secrets() -> None:
    """Fetch credentials from Secrets Manager by NAME so the values never land on
    disk. No-op when ALERT_AGENT_SECRET_NAME is unset (local dev uses direct env
    vars). Fail-soft: a fetch failure logs and leaves the env fallbacks in place.
    """
    global LLM_PROXY_API_KEY, DISCORD_WEBHOOK_URL
    if not SECRET_NAME:
        log.info("no ALERT_AGENT_SECRET_NAME set; using direct env vars (local dev)")
        return
    try:
        import boto3  # lazy: local runs/tests without boto3 still import the module

        raw = boto3.client("secretsmanager", region_name=AWS_REGION) \
            .get_secret_value(SecretId=SECRET_NAME)["SecretString"]
        data = json.loads(raw)
        LLM_PROXY_API_KEY = data.get("llm_proxy_api_key", LLM_PROXY_API_KEY)
        DISCORD_WEBHOOK_URL = data.get("discord_webhook_url", DISCORD_WEBHOOK_URL)
        log.info("loaded credentials from Secrets Manager (%s)", SECRET_NAME)
    except Exception:  # noqa: BLE001 — never crash on a secret fetch; degrade to no follow-up
        log.warning("could not load secret %s; follow-ups disabled until fixed", SECRET_NAME, exc_info=True)


# In-memory cooldown: groupKey -> last-processed epoch seconds. Process-local is
# fine — a restart just forgets cooldowns, which is safe (worst case: one extra
# follow-up). See _under_cooldown.
_last_seen: dict[str, float] = {}
_cooldown_lock = threading.Lock()


# --- guardrails (run BEFORE any LLM call; each returns a skip-reason or None) -----
def _skip_reason(payload: dict) -> str | None:
    """Return a string reason to skip (logged, no follow-up), or None to proceed.

    Order matters: cheapest / most-common skips first, all before spending tokens.
    """
    alerts = payload.get("alerts")
    if not isinstance(alerts, list) or not alerts:
        return "malformed: no alerts array"

    firing = [a for a in alerts if a.get("status") == "firing"]
    if payload.get("status") == "resolved" and not firing:
        return "resolved and nothing firing"

    if not firing:
        return "no firing alerts in payload"

    return None


def _under_cooldown(group_key: str) -> bool:
    """True if this groupKey was processed within COOLDOWN_SECONDS. Records now if not.

    Caps a crash-looping alert at ~ (3600/COOLDOWN) LLM calls/group/hour.
    """
    now = time.monotonic()
    with _cooldown_lock:
        last = _last_seen.get(group_key)
        if last is not None and (now - last) < COOLDOWN_SECONDS:
            return True
        _last_seen[group_key] = now
        return False


# --- LLM proxy client (OpenAI-compatible /v1/chat/completions) --------------------
_SYSTEM_PROMPT = (
    "You explain the likely cause of an infrastructure alert in two lines, for an "
    "on-call engineer. Cite specific values; never invent data. If the information "
    "is thin, say 'insufficient data to determine cause'. No future tense, no "
    "narration. Output exactly:\nWhat happened: <one sentence>\nTry next: <one action>"
)


def _ask_llm(messages: list[dict]) -> dict | None:
    """One OpenAI-compatible chat completion via the proxy. Returns the assistant
    message dict (may carry tool_calls once tools are wired), or None on ANY failure
    — fail-soft: a broken LLM path must degrade to 'no follow-up', never a crash.
    """
    if not LLM_PROXY_API_KEY or not LLM_MODEL:
        log.warning("llm not configured (LLM_PROXY_API_KEY / LLM_MODEL unset); no follow-up")
        return None
    try:
        resp = httpx.post(
            f"{LLM_PROXY_URL}/v1/chat/completions",
            headers={"Authorization": f"Bearer {LLM_PROXY_API_KEY}"},
            json={"model": LLM_MODEL, "messages": messages},
            timeout=LLM_TIMEOUT_SECONDS,
        )
        resp.raise_for_status()
        body = resp.json()
        usage = body.get("usage", {})
        log.info("llm ok: model=%s tokens=%s", LLM_MODEL, usage.get("total_tokens", "?"))
        return body["choices"][0]["message"]
    except (httpx.HTTPError, KeyError, IndexError, ValueError) as exc:
        log.warning("llm call failed (%s); no follow-up", type(exc).__name__)
        return None


# --- MCP client (Person A's observability tools, streamable HTTP) -----------------
async def _fetch_mcp_tools_async() -> list[dict]:
    """Connect to the MCP server, list its tools, and translate each to OpenAI
    function-calling format. The MCP inputSchema IS a JSON schema, so it maps 1:1.
    """
    from mcp import ClientSession  # lazy: structural runs/tests don't need the SDK
    from mcp.client.streamable_http import streamablehttp_client

    async with streamablehttp_client(MCP_URL) as (read, write, _):
        async with ClientSession(read, write) as session:
            await session.initialize()
            listed = await session.list_tools()
            return [
                {
                    "type": "function",
                    "function": {
                        "name": tool.name,
                        "description": tool.description or "",
                        "parameters": tool.inputSchema,
                    },
                }
                for tool in listed.tools
            ]


def _list_mcp_tools() -> list[dict]:
    """Sync wrapper: return the MCP tools in OpenAI format, or [] on any failure.
    Fail-soft — if the MCP server is down the agent still drafts from the alert
    labels alone (a thinner, but non-crashing, follow-up).
    """
    try:
        tools = asyncio.run(_fetch_mcp_tools_async())
        log.info("mcp: %d tool(s) available (%s)",
                 len(tools), ", ".join(t["function"]["name"] for t in tools) or "none")
        return tools
    except Exception as exc:  # noqa: BLE001 — MCP being down must not break the worker
        log.warning("mcp connect/list_tools failed (%s); proceeding without tools", type(exc).__name__)
        return []


# --- the background worker (day 2 fills the middle; day 1 stubs it) ---------------
def _process(payload: dict) -> None:
    """Do the fallible work off the request thread. MUST NOT raise to the caller."""
    try:
        reason = _skip_reason(payload)
        if reason:
            log.info("skip: %s", reason)
            return

        group_key = payload.get("groupKey", "<no-groupKey>")
        if _under_cooldown(group_key):
            log.info("skip: cooldown active for groupKey=%s", group_key)
            return

        alert = next(a for a in payload["alerts"] if a.get("status") == "firing")
        labels = alert.get("labels", {})
        annotations = alert.get("annotations", {})
        log.info(
            "investigating: alertname=%s severity=%s service=%s env=%s",
            labels.get("alertname"), labels.get("severity"),
            labels.get("service"), labels.get("env"),
        )

        # Discover the observability tools Person A's MCP server exposes. Empty on
        # failure (fail-soft) — the draft below still runs, just without tool access.
        tools = _list_mcp_tools()

        # Day-2b: a single completion, tools ADVERTISED to the model but not yet
        # executed — proves the MCP connection + tool translation. The full loop
        # (run the model's tool_calls via session.call_tool, feed results back,
        # iterate with caps) slots in here next.
        messages = [
            {"role": "system", "content": _SYSTEM_PROMPT},
            {"role": "user", "content": "Alert fired:\n"
             f"labels: {json.dumps(labels)}\nannotations: {json.dumps(annotations)}"},
        ]
        answer = _ask_llm(messages)
        if answer is None:
            return  # already logged; no follow-up
        if answer.get("tool_calls"):
            log.info("model requested %d tool call(s) — loop not wired yet (next step)",
                     len(answer["tool_calls"]))
        log.info("likely-cause draft:\n%s", answer.get("content", "<no content>"))

        # TODO(next): the tool LOOP — pass `tools` to _ask_llm, execute each
        #   tool_call via session.call_tool(name, args), append role:"tool" results,
        #   repeat (caps: 5 iters, ~8k tokens, 30s/tool), then conclude.
        # TODO(day2): POST a blue embed to the Discord webhook (fail-soft).
    except Exception:  # noqa: BLE001 — fail-soft is the whole point: never crash the worker
        log.warning("follow-up dropped: unhandled error in background worker", exc_info=True)


# --- the HTTP receiver: parse -> 200 immediately -> hand off -----------------------
class _Handler(BaseHTTPRequestHandler):
    def do_POST(self) -> None:  # noqa: N802 (http.server API)
        try:
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length else b""
            payload = json.loads(raw or b"{}")
        except (ValueError, TypeError):
            # Even a bad body gets a 200 — Grafana retries non-200s and we never
            # want retries. We just drop the follow-up.
            log.warning("malformed request body; dropping")
            self._respond_200()
            return

        # Respond FIRST, work LATER — Grafana must never wait on the LLM.
        self._respond_200()
        threading.Thread(target=_process, args=(payload,), daemon=True).start()

    def _respond_200(self) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"status":"accepted"}')

    def log_message(self, *_args) -> None:
        pass  # silence the default per-request stderr spam; we log what we care about


def main() -> None:
    _load_secrets()  # fetch credentials into memory before we start serving
    server = ThreadingHTTPServer((LISTEN_HOST, LISTEN_PORT), _Handler)
    log.info("alert-agent listening on http://%s:%d (cooldown=%ds)",
             LISTEN_HOST, LISTEN_PORT, COOLDOWN_SECONDS)
    server.serve_forever()


if __name__ == "__main__":
    main()
