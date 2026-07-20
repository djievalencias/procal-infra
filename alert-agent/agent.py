#!/usr/bin/env python3
"""alert-agent — turns a firing Grafana alert into an AI "likely cause" follow-up in Discord.

Entrypoint: the HTTP receiver + startup. The pipeline lives in the other modules:
  config.py       all settings + runtime secret fetch (secrets never touch disk)
  guardrails.py   skip checks + cooldown (before any token is spent)
  llm.py          the OpenAI-compatible proxy client + system prompt
  investigate.py  the capped MCP tool loop (async; see its sync/async map)
  notify.py       the blue Discord embed with the cost footer
  worker.py       process(): guardrails -> investigate -> notify

THE ONE PRINCIPLE (do not violate): the primary alert is delivered by Grafana
itself, independently of this service. We only ever ADD a follow-up. Therefore:
  1. Respond 200 to Grafana IMMEDIATELY (before any slow work) so Grafana never
     retries and never blocks on us.
  2. Do all slow/fallible work in a BACKGROUND thread (worker.process).
  3. Every failure degrades to "no follow-up", never "no alert" and never a
     crash loop.
"""
from __future__ import annotations

import json
import logging
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import config
import worker

log = logging.getLogger("alert-agent")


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
        threading.Thread(target=worker.process, args=(payload,), daemon=True).start()

    def _respond_200(self) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(b'{"status":"accepted"}')

    def log_message(self, *_args) -> None:
        pass  # silence the default per-request stderr spam; we log what we care about


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    config.load_secrets()  # fetch credentials into memory before we start serving
    server = ThreadingHTTPServer((config.LISTEN_HOST, config.LISTEN_PORT), _Handler)
    log.info("alert-agent listening on http://%s:%d (cooldown=%ds)",
             config.LISTEN_HOST, config.LISTEN_PORT, config.COOLDOWN_SECONDS)
    server.serve_forever()


if __name__ == "__main__":
    main()
