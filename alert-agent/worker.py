"""The background worker: guardrails -> investigate -> notify.

Runs in a daemon thread per webhook; MUST never raise (fail-soft is the design).
"""
from __future__ import annotations

import asyncio
import logging
import time

import guardrails
import notify
from investigate import investigate

log = logging.getLogger("alert-agent")


def process(payload: dict) -> None:
    """Do the fallible work off the request thread. MUST NOT raise to the caller."""
    try:
        reason = guardrails.skip_reason(payload)
        if reason:
            log.info("skip: %s", reason)
            return

        group_key = payload.get("groupKey", "<no-groupKey>")
        if guardrails.under_cooldown(group_key):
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

        # Own event loop per alert — this worker thread has none (see investigate.py's
        # sync/async map). Returns the model's two-line conclusion + cost stats.
        started = time.monotonic()
        conclusion, stats = asyncio.run(investigate(labels, annotations))
        if not conclusion:
            return  # already logged; no follow-up
        log.info("likely-cause:\n%s", conclusion)

        notify.post_discord(labels.get("alertname", "unknown"), conclusion, stats,
                            latency_s=time.monotonic() - started)
    except Exception:  # noqa: BLE001 — fail-soft is the whole point: never crash the worker
        log.warning("follow-up dropped: unhandled error in background worker", exc_info=True)
