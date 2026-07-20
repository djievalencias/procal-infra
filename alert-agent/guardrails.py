"""Guardrails — every check that runs BEFORE any token is spent."""
from __future__ import annotations

import logging
import threading
import time

import config

log = logging.getLogger("alert-agent")

# In-memory cooldown: groupKey -> last-processed monotonic seconds. Process-local
# is fine — a restart forgets cooldowns, which is safe (worst case: one extra
# follow-up).
_last_seen: dict[str, float] = {}
_cooldown_lock = threading.Lock()


def skip_reason(payload: dict) -> str | None:
    """Return a reason to skip (logged, no follow-up), or None to proceed.

    Order matters: cheapest / most-common skips first.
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


def under_cooldown(group_key: str) -> bool:
    """True if this groupKey was processed within COOLDOWN_SECONDS; records now if not.

    Caps a crash-looping alert at ~(3600/COOLDOWN) LLM calls/group/hour.
    """
    now = time.monotonic()
    with _cooldown_lock:
        last = _last_seen.get(group_key)
        if last is not None and (now - last) < config.COOLDOWN_SECONDS:
            return True
        _last_seen[group_key] = now
        return False
