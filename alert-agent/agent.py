#!/usr/bin/env python3
"""alert-agent — turns a firing Grafana alert into an AI "likely cause" follow-up in Discord.

STATUS: complete pipeline — receiver + guardrails + runtime secret fetch + the
capped MCP tool loop (the model queries the observability tools before concluding)
+ Discord embed delivery with the cost footer. Remaining work is integration, not
code: proxy discovery picks LLM_MODEL, and the drills in docs/alert-agent-runbook.md.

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
# Tool-loop caps (all three, no exceptions — a crash-looping model can't run away).
MAX_TOOL_ITERS = int(os.environ.get("ALERT_AGENT_MAX_ITERS", "5"))
TOKEN_BUDGET = int(os.environ.get("ALERT_AGENT_TOKEN_BUDGET", "8000"))
TOOL_TIMEOUT_SECONDS = int(os.environ.get("ALERT_AGENT_TOOL_TIMEOUT", "30"))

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
    "on-call engineer. Use the tools to check logs/metrics before concluding. Cite "
    "specific values; never invent data. If the data is thin, say 'insufficient data "
    "to determine cause'. No future tense, no narration. Output exactly:\n"
    "What happened: <one sentence>\nTry next: <one action>"
)


def _ask_llm(messages: list[dict], tools: list[dict] | None = None) -> dict | None:
    """One OpenAI-compatible chat completion via the proxy. Returns the full response
    body (the caller reads choices[0].message + usage), or None on ANY failure —
    fail-soft: a broken LLM path degrades to 'no follow-up', never a crash.
    """
    if not LLM_PROXY_API_KEY or not LLM_MODEL:
        log.warning("llm not configured (LLM_PROXY_API_KEY / LLM_MODEL unset); no follow-up")
        return None
    payload = {"model": LLM_MODEL, "messages": messages}
    if tools:
        payload["tools"] = tools
    try:
        resp = httpx.post(
            f"{LLM_PROXY_URL}/v1/chat/completions",
            headers={"Authorization": f"Bearer {LLM_PROXY_API_KEY}"},
            json=payload,
            timeout=LLM_TIMEOUT_SECONDS,
        )
        resp.raise_for_status()
        return resp.json()
    except (httpx.HTTPError, ValueError) as exc:
        log.warning("llm call failed (%s); no follow-up", type(exc).__name__)
        return None


def _message_of(body: dict | None) -> dict | None:
    """Safely pull the assistant message out of a chat-completion body."""
    try:
        return body["choices"][0]["message"] if body else None
    except (KeyError, IndexError, TypeError):
        return None


# --- MCP client + the tool loop (Person A's observability tools, streamable HTTP) --
def _to_openai_tool(tool) -> dict:
    """One MCP tool -> OpenAI function-calling format (inputSchema IS a JSON schema)."""
    return {
        "type": "function",
        "function": {
            "name": tool.name,
            "description": tool.description or "",
            "parameters": tool.inputSchema,
        },
    }


def _mcp_result_text(result) -> str:
    """Flatten an MCP CallToolResult's content blocks to text for the model."""
    parts = [getattr(block, "text", None) for block in getattr(result, "content", [])]
    parts = [p for p in parts if p]
    return "\n".join(parts) if parts else "(no content)"


async def _run_tool(session, call: dict) -> str:
    """Execute one tool_call via MCP, capped at TOOL_TIMEOUT_SECONDS. A failure or
    timeout returns an error string to the model (the loop continues) — never raises."""
    fn = call.get("function", {})
    name = fn.get("name", "")
    try:
        args = json.loads(fn.get("arguments") or "{}")
        result = await asyncio.wait_for(session.call_tool(name, args), timeout=TOOL_TIMEOUT_SECONDS)
        log.info("tool ok: %s", name)
        return _mcp_result_text(result)
    except asyncio.TimeoutError:
        log.warning("tool timeout: %s", name)
        return json.dumps({"error": "timeout"})
    except Exception as exc:  # noqa: BLE001 — a bad tool call must not abort the loop
        log.warning("tool failed: %s (%s)", name, type(exc).__name__)
        return json.dumps({"error": type(exc).__name__})


async def _tool_loop(session, messages: list[dict], tools: list[dict]) -> tuple[str | None, dict]:
    """Send messages+tools to the model; run any tool_calls via MCP; feed results
    back; repeat. Bounded by MAX_TOOL_ITERS and TOKEN_BUDGET. Returns
    (final text, stats) — stats feeds the Discord footer's cost line."""
    spent = 0
    iters = 0
    for _ in range(MAX_TOOL_ITERS):
        iters += 1
        body = await asyncio.to_thread(_ask_llm, messages, tools)
        message = _message_of(body)
        if message is None:
            return None, {"tokens": spent, "iters": iters}
        spent += (body or {}).get("usage", {}).get("total_tokens", 0)
        calls = message.get("tool_calls")
        if not calls:
            return message.get("content"), {"tokens": spent, "iters": iters}  # the model concluded
        messages.append(message)  # the assistant turn carrying the tool_calls
        for call in calls:
            output = await _run_tool(session, call)
            messages.append({"role": "tool", "tool_call_id": call.get("id"), "content": output})
        if spent >= TOKEN_BUDGET:
            log.info("token budget hit (%d tok); forcing conclusion", spent)
            break
    # ran out of iterations/budget → force a text conclusion (no tools this pass)
    messages.append({"role": "user",
                     "content": "Stop investigating. Write your conclusion from what you have."})
    body = await asyncio.to_thread(_ask_llm, messages)
    spent += (body or {}).get("usage", {}).get("total_tokens", 0)
    return (_message_of(body) or {}).get("content"), {"tokens": spent, "iters": iters}


async def _investigate_async(labels: dict, annotations: dict) -> tuple[str | None, dict]:
    """Open the MCP session, discover tools, and run the tool loop. If MCP is
    unreachable, degrade to one tool-less completion (thinner, but not broken).
    Returns (conclusion, stats) like _tool_loop."""
    messages = [
        {"role": "system", "content": _SYSTEM_PROMPT},
        {"role": "user", "content": "Alert fired:\n"
         f"labels: {json.dumps(labels)}\nannotations: {json.dumps(annotations)}"},
    ]
    try:
        # Imports inside the try: a missing/broken MCP SDK degrades to the
        # labels-only fallback below, same as an unreachable server.
        from mcp import ClientSession
        from mcp.client.streamable_http import streamablehttp_client

        async with streamablehttp_client(MCP_URL) as (read, write, _):
            async with ClientSession(read, write) as session:
                await session.initialize()
                listed = await session.list_tools()
                tools = [_to_openai_tool(t) for t in listed.tools]
                log.info("mcp: %d tool(s) (%s)", len(tools),
                         ", ".join(t["function"]["name"] for t in tools) or "none")
                return await _tool_loop(session, messages, tools)
    except Exception as exc:  # noqa: BLE001 — MCP down must not break the worker
        log.warning("mcp unavailable (%s); drafting from labels only", type(exc).__name__)
        body = await asyncio.to_thread(_ask_llm, messages)
        tokens = (body or {}).get("usage", {}).get("total_tokens", 0)
        return (_message_of(body) or {}).get("content"), {"tokens": tokens, "iters": 0}


# --- Discord delivery (the follow-up embed; fail-soft like everything else) --------
_EMBED_BLUE = 0x3498DB  # advisory blue — visually distinct from Grafana's red primary


def _post_discord(alertname: str, conclusion: str, stats: dict, latency_s: float) -> None:
    """POST the two-line conclusion as a blue embed. The footer makes the cost of
    every follow-up visible forever (model · tokens · iterations · latency).
    Fail-soft: any failure logs a WARNING and drops the follow-up."""
    if not DISCORD_WEBHOOK_URL:
        log.warning("discord webhook not configured; follow-up dropped")
        return
    footer = (f"{LLM_MODEL} · {stats.get('tokens', 0) / 1000:.1f}k tok · "
              f"{stats.get('iters', 0)} iters · {latency_s:.1f}s")
    embed = {
        "title": f"🤖 Likely cause — {alertname}",
        "description": conclusion,
        "color": _EMBED_BLUE,
        "footer": {"text": footer},
    }
    try:
        resp = httpx.post(DISCORD_WEBHOOK_URL, json={"embeds": [embed]}, timeout=10)
        resp.raise_for_status()
        log.info("follow-up delivered (%s)", footer)
    except httpx.HTTPError as exc:  # fail-soft: Discord down = no follow-up, never a crash
        log.warning("discord delivery failed (%s); follow-up dropped", type(exc).__name__)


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

        # Run the MCP tool loop (own event loop per alert — this worker thread has
        # none). Returns the model's two-line conclusion + cost stats.
        started = time.monotonic()
        conclusion, stats = asyncio.run(_investigate_async(labels, annotations))
        if not conclusion:
            return  # already logged; no follow-up
        log.info("likely-cause:\n%s", conclusion)

        _post_discord(labels.get("alertname", "unknown"), conclusion, stats,
                      latency_s=time.monotonic() - started)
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
