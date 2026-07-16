#!/usr/bin/env python3
"""alert-agent — turns a firing Grafana alert into an AI "likely cause" follow-up in Discord.

DAY-1 SLICE: receiver + guardrails only. The LLM tool-loop (day 2) and Discord
delivery are stubbed with clearly-marked TODOs so the HTTP/guardrail shape can be
built and tested with zero external dependencies (no MCP, no proxy, no Grafana).

THE ONE PRINCIPLE (do not violate): the primary alert is delivered by Grafana
itself, independently of this service. We only ever ADD a follow-up. Therefore:
  1. Respond 200 to Grafana IMMEDIATELY (before any slow work) so Grafana never
     retries and never blocks on us.
  2. Do all slow/fallible work (guardrails, LLM, Discord) in a BACKGROUND thread.
  3. Every failure degrades to "no follow-up", never "no alert" and never a crash
     loop. Wrap the whole background path so an exception can't take the box down.
"""
from __future__ import annotations

import json
import logging
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# --- config (env-driven; the ansible role renders these — day 3) -----------------
LISTEN_HOST = os.environ.get("ALERT_AGENT_HOST", "127.0.0.1")  # localhost-only = the security model
LISTEN_PORT = int(os.environ.get("ALERT_AGENT_PORT", "9099"))
COOLDOWN_SECONDS = int(os.environ.get("ALERT_AGENT_COOLDOWN", "300"))  # 5 min per groupKey

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(message)s",
)
log = logging.getLogger("alert-agent")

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
        log.info(
            "would investigate: alertname=%s severity=%s service=%s env=%s",
            labels.get("alertname"), labels.get("severity"),
            labels.get("service"), labels.get("env"),
        )

        # TODO(day2): connect MCP (list_tools) -> translate to OpenAI tools ->
        #   tool-loop against the proxy (caps: 5 iters, ~8k tokens, 30s/tool) ->
        #   build the two-line conclusion.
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
    server = ThreadingHTTPServer((LISTEN_HOST, LISTEN_PORT), _Handler)
    log.info("alert-agent listening on http://%s:%d (cooldown=%ds)",
             LISTEN_HOST, LISTEN_PORT, COOLDOWN_SECONDS)
    server.serve_forever()


if __name__ == "__main__":
    main()
