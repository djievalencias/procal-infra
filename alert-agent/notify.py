"""Discord delivery — the follow-up embed. (Named notify.py: a local discord.py
would shadow the discord library name for anyone who later installs it.)"""
from __future__ import annotations

import logging

import httpx

import config

log = logging.getLogger("alert-agent")

EMBED_BLUE = 0x3498DB  # advisory blue — visually distinct from Grafana's red primary


def post_discord(alertname: str, conclusion: str, stats: dict, latency_s: float) -> None:
    """POST the two-line conclusion as a blue embed. The footer makes the cost of
    every follow-up visible forever (model · tokens · iterations · latency).
    Fail-soft: any failure logs a WARNING and drops the follow-up."""
    if not config.DISCORD_WEBHOOK_URL:
        log.warning("discord webhook not configured; follow-up dropped")
        return
    footer = (f"{config.LLM_MODEL} · {stats.get('tokens', 0) / 1000:.1f}k tok · "
              f"{stats.get('iters', 0)} iters · {latency_s:.1f}s")
    embed = {
        "title": f"🤖 Likely cause — {alertname}",
        "description": conclusion,
        "color": EMBED_BLUE,
        "footer": {"text": footer},
    }
    try:
        resp = httpx.post(config.DISCORD_WEBHOOK_URL, json={"embeds": [embed]}, timeout=10)
        resp.raise_for_status()
        log.info("follow-up delivered (%s)", footer)
    except httpx.HTTPError as exc:  # Discord down = no follow-up, never a crash
        log.warning("discord delivery failed (%s); follow-up dropped", type(exc).__name__)
