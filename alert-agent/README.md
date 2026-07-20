# alert-agent

A small Python service that turns a firing Grafana alert into an AI-written
"likely cause" follow-up message in Discord. It **adds** a message; it never
delivers the primary alert — Grafana does that itself, independently.

> **The one rule:** respond `200` to Grafana immediately, do the slow work in a
> background thread, and let every failure degrade to *"no follow-up"* — never
> *"no alert"*, never a crash loop.

## Architecture

```
Grafana alerting ─contact point: Discord──────► Discord           (primary alert, no AI)
        └─contact point: webhook──► alert-agent :9099 (grafana box, localhost)
                                       │ tool-calling loop via the OpenAI-compatible LLM proxy
                                       ▼
                                  MCP server :8088 (Person A) ──► Loki / Mimir / Tempo / Grafana
alert-agent ─follow-up "likely cause" embed──► same Discord channel
```

We consume the MCP server's tools; we never query Loki/Mimir directly.

## Code map

```
agent.py        entrypoint: HTTP receiver (200-first, background thread) + startup
config.py       ALL settings + runtime secret fetch (read via config.X — never from-import
                mutable values, or you snapshot the empty pre-secret string)
guardrails.py   skip checks + per-groupKey cooldown (before any token is spent)
llm.py          OpenAI-compatible proxy client + the system prompt
investigate.py  the capped MCP tool loop (async — its docstring maps the sync/async hops)
notify.py       blue Discord embed + cost footer
worker.py       process(): guardrails -> investigate -> notify (never raises)
```

## Build status

- [x] **Day 1** — receiver (`200`-then-background-thread) + guardrails (resolved-skip,
      5-min cooldown per groupKey, malformed-skip). No external deps.
- [x] **Day 2** — MCP tool-loop (capped: 5 iters / ~8k tokens / 30s per tool) +
      Discord embed delivery with the cost footer.
- [x] **Day 3** — `alert_agent` ansible role (venv + hardened unit, molecule) wired
      into `site.yml`; remaining: proxy discovery, MCP integration, the drills.

## Poke it locally (no MCP, no proxy, no Grafana needed)

```bash
cd alert-agent
python3 agent.py                       # listens on 127.0.0.1:9099

# in another terminal — a canned firing alert (inline; adapted from the Grafana webhook shape):
curl -sS -X POST localhost:9099 -H 'Content-Type: application/json' -d '{
  "status": "firing", "groupKey": "local-test",
  "alerts": [{ "status": "firing",
    "labels": { "alertname": "AppTargetDown", "severity": "critical", "service": "maps", "env": "staging" },
    "annotations": { "summary": "maps down", "description": "maps (staging) returned up=0" } }]
}'; echo   # -> logs "investigating: ... maps ... staging" (then degrades fail-soft without LLM config)

curl -sS -X POST localhost:9099 --data 'not json'; echo   # -> 200, logs "malformed request body; dropping"
# repeat the first curl within 5 min -> logs "skip: cooldown active ..."
```

Every request returns `{"status":"accepted"}` **immediately**; the outcome shows
up in the agent's log line, not the HTTP response. That separation IS the design.

## Config (env vars — the ansible role renders these on the box)

| Var | Default | Meaning |
|---|---|---|
| `ALERT_AGENT_HOST` | `127.0.0.1` | bind address — localhost-only is the security model |
| `ALERT_AGENT_PORT` | `9099` | listen port (Grafana's webhook contact point targets this) |
| `ALERT_AGENT_COOLDOWN` | `300` | seconds per `groupKey` before another follow-up is allowed |
| `LLM_PROXY_URL` | — | (day 2) OpenAI-compatible proxy base URL |
| `LLM_PROXY_API_KEY` | — | (day 2) from Secrets Manager `group5-procal-ai-sm` |
| `LLM_MODEL` | — | (day 2) the Haiku-class model chosen below |
| `DISCORD_WEBHOOK_URL` | — | (day 2) from the same secret |
| `MCP_URL` | — | (day 2) `http://localhost:8088/mcp` on the grafana box |

---

## Proxy discovery notes (Step 1 — FILL THIS IN before day 2)

Run with the key from Secrets Manager (`group5-procal-ai-sm` → `llm_proxy_api_key`):

```bash
export LLM_PROXY_API_KEY=...   # do NOT commit this

# 1. models available
curl -s https://llm.devopsinstitute.id/v1/models \
  -H "Authorization: Bearer $LLM_PROXY_API_KEY" | jq '.data[].id'

# 2. chat works
curl -s https://llm.devopsinstitute.id/v1/chat/completions \
  -H "Authorization: Bearer $LLM_PROXY_API_KEY" -H "Content-Type: application/json" \
  -d '{"model":"<pick>","messages":[{"role":"user","content":"say ok"}]}' | jq .

# 3. TOOL CALLING works (critical — the whole design needs this)
curl -s https://llm.devopsinstitute.id/v1/chat/completions \
  -H "Authorization: Bearer $LLM_PROXY_API_KEY" -H "Content-Type: application/json" \
  -d '{"model":"<pick>","messages":[{"role":"user","content":"what time is it in Jakarta?"}],
       "tools":[{"type":"function","function":{"name":"get_time","description":"Get current time in a city","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}}}]}' \
  | jq '.choices[0].message'   # EXPECT tool_calls, not prose
```

Record findings here (do not leave blank before day 2):

- **Models available:** _TODO_
- **Model chosen (Haiku-class):** _TODO_ — optimizing for volume/cost, not brilliance
- **Tool-calling confirmed?** _TODO (yes/no — must be yes)_
- **Rate limits / quirks:** _TODO_

## Fail-soft matrix (day 2/3 — each row is a TEST, not a suggestion)

| Failure | Correct behavior |
|---|---|
| Proxy 401/403/429/5xx/timeout | log WARNING, no follow-up, exit clean |
| MCP server down | log WARNING, no follow-up (decision: answer from labels alone? document here) |
| Discord webhook fails | log WARNING, drop |
| Malformed webhook payload | log WARNING, drop (already handled, day 1) |
| Process crashes | systemd `Restart=always`; primary alerts unaffected |
