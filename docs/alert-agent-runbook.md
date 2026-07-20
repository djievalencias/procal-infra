# Alert-agent runbook (Person B build guide)

You are building the **alert-agent**: a small Python service that turns a
firing Grafana alert into an AI-written "likely cause" message in Discord.
It is one half of a two-person build; the other half (Person A) is an **MCP
server** exposing our observability stack as query tools. You consume those
tools — you never query Loki/Mimir directly.

## The picture

```
Grafana alerting ──(contact point: Discord)──────────► Discord channel   (primary alert, zero AI)
        └─(contact point: webhook)──► alert-agent :9099   ← YOU BUILD THIS (grafana box, localhost)
                                          │  tool-calling loop via
                                          │  https://llm.devopsinstitute.id  (OpenAI-compatible)
                                          ▼
                                     MCP server :8088     ← Person A builds this
                                          │
                                     localhost Loki / Mimir / Tempo / Grafana APIs

alert-agent ──(follow-up "likely cause" embed)──► same Discord channel
```

Non-negotiable principle: **the primary alert is delivered by Grafana itself,
before and independent of you.** Your service can only ever ADD a follow-up
message. Every failure mode in your code must degrade to "no follow-up",
never "no alert". If you remember one thing, remember this.

## Prerequisites (get these before writing code)

| Thing | Where |
|---|---|
| LLM proxy API key | Secrets Manager secret `group5-procal-ai-sm`, key `llm_proxy_api_key` (Valen populates; ask him if empty) |
| Discord webhook URL | same secret, key `discord_webhook_url` |
| MCP server endpoint | `http://localhost:8088/mcp` on the grafana box; for local dev, Person A's stub over the VPN (ask for the URL day 1) |
| Repo | `procal-infra-5`, your code lives in a new top-level dir `alert-agent/` |
| Reference implementation | `/Users/djievalenciasantoso/devops_projects/aform-group9/docs/alerts/discord-relay/relay.py` + its README — another group's working version of this exact idea (theirs queries backends directly; ours goes through MCP). Steal the prompt and guardrails, not the query code. |

## Step 1 — proxy discovery (~30 min, do this first)

The LLM proxy is OpenAI-compatible. Verify with the key in hand:

```bash
# what models exist?
curl -s https://llm.devopsinstitute.id/v1/models \
  -H "Authorization: Bearer $LLM_PROXY_API_KEY" | jq '.data[].id'

# does chat completion work?
curl -s https://llm.devopsinstitute.id/v1/chat/completions \
  -H "Authorization: Bearer $LLM_PROXY_API_KEY" -H "Content-Type: application/json" \
  -d '{"model":"<pick-one>","messages":[{"role":"user","content":"say ok"}]}' | jq .

# does TOOL CALLING work? (critical — the whole design depends on it)
curl -s https://llm.devopsinstitute.id/v1/chat/completions \
  -H "Authorization: Bearer $LLM_PROXY_API_KEY" -H "Content-Type: application/json" \
  -d '{"model":"<pick-one>","messages":[{"role":"user","content":"what time is it in Jakarta?"}],
       "tools":[{"type":"function","function":{"name":"get_time","description":"Get current time in a city","parameters":{"type":"object","properties":{"city":{"type":"string"}},"required":["city"]}}}]}' | jq '.choices[0].message'
```

Expected on the last one: `tool_calls` in the response, not prose. Pick a
**Haiku-class (small/fast/cheap) model** — this runs on every alert; we are
optimizing for volume, not brilliance. **Record everything you learn in
`alert-agent/README.md`** (model chosen, quirks, rate limits).

## Step 2 — the webhook receiver

- Python 3.11+, dependencies: `httpx`, `mcp` (the MCP Python SDK, for the
  client) and `boto3` (runtime secret fetch — see Step 8). Keep it minimal —
  no web framework needed; `http.server` or `uvicorn`+few lines both fine.
- Listen on **127.0.0.1:9099 only**. Grafana POSTs from the same box, so no
  firewall/SG changes — and being localhost-only is your security model.
- Grafana sends the standard alerting webhook JSON. The fields you care about:

```json
{
  "status": "firing",                  // or "resolved"
  "groupKey": "...",                   // your cooldown key
  "alerts": [{
    "status": "firing",
    "labels":      { "alertname": "AppTargetDown", "severity": "critical",
                     "category": "availability", "service": "maps", "env": "staging" },
    "annotations": { "summary": "🔴 App down — ...", "description": "maps (staging) returned up=0 ..." },
    "startsAt": "..."
  }]
}
```

The label/annotation vocabulary comes from Sherly's rules file
(`ansible/roles/grafana/files/alerting/procal-alert-rules-import.yaml`) — read
it; `severity`, `category`, `service`, `env` are your prompt's raw material.

## Step 3 — guardrails BEFORE any LLM call

Run these checks first, in this order; each one exits without spending tokens:

1. `status == "resolved"` and nothing firing → skip entirely.
2. **Cooldown: 5 minutes per `groupKey`** (in-memory dict is fine). Worst case
   (crash-looping alert) this caps you at ~12 LLM calls/group/hour.
3. Payload malformed / empty alerts → log at WARNING, skip.

## Step 4 — the tool loop (the interesting part)

1. Connect to the MCP server (`http://localhost:8088/mcp`, streamable HTTP)
   and call `list_tools()`. You'll get ~5 tools (query_loki, query_mimir,
   query_tempo, list_active_alerts, get_recent_deploys) with JSON schemas.
2. Translate each MCP tool into OpenAI function-calling format:
   `{"type":"function","function":{"name":..., "description":..., "parameters": <the MCP inputSchema>}}`.
   This is nearly 1:1 — the MCP `inputSchema` IS a JSON schema.
3. Loop: send messages+tools to the proxy → if the model returns
   `tool_calls`, execute each via the MCP client (`call_tool(name, args)`),
   append results as `role:"tool"` messages → repeat.
4. **Hard caps** (all three, no exceptions):
   - max **5 iterations**, then inject a final user message: "Stop
     investigating. Write your conclusion from what you have."
   - **~8k token budget** total (count from the proxy's `usage` fields; abort
     the loop when exceeded and force the wrap-up).
   - **30s timeout per tool call**; a timed-out tool returns
     `{"error":"timeout"}` to the model, the loop continues.

## Step 5 — the prompt (anti-hallucination rules)

Adapt `build_prompt()` from the aform relay. The system prompt MUST demand:

- **Cite specific values** from tool results ("http_requests_total 5xx rate
  hit 8.2% at 14:03") — never vague ("errors increased").
- **Admit thin data.** If the tools returned little, say so: "insufficient
  data to determine cause" is a *valid and good* answer. Do not invent.
- **No future tense, no narration.** Ban "I will check…" — conclusions only.
- **Output format, exactly two lines:**
  ```
  What happened: <one sentence, cited>
  Try next: <one concrete action for the on-call human>
  ```
- Include the alert's own labels/annotations in the first user message —
  the model should start from what Grafana already knows.

## Step 6 — Discord delivery

- POST to the webhook URL as an **embed**, visually distinct from Grafana's
  primary alert (Grafana's are red/orange; use **blue** — advisory color).
- Title: `🤖 Likely cause — <alertname>`. Body: the two lines.
- Footer: `model · ~tokens used · loop iterations · latency` (e.g.
  `haiku · 3.1k tok · 2 iters · 4.2s`) — this makes cost visible forever.

## Step 7 — fail-soft matrix (test each one)

| Failure | Correct behavior |
|---|---|
| Proxy 401/403/429/5xx/timeout | log WARNING, no follow-up, exit 0 |
| MCP server down | log WARNING, no follow-up (or answer from alert labels alone — your call, document it) |
| Discord webhook fails | log WARNING, drop |
| Malformed webhook payload | log WARNING, drop |
| Your process crashes | systemd `Restart=always`; primary alerts unaffected (they never touch you) |

At no point may any of these produce a crash loop that eats the box, or block
the HTTP response to Grafana (respond 200 immediately; do the LLM work in a
background thread — Grafana retries non-200s, and you don't want retries).

## Step 8 — deploy (ansible role `alert_agent`)

Mirror the `mcp_server` role Person A writes (or `gitea_runner` for the
secret-fetch pattern):
- venv at `/opt/alert-agent`, code copied from the repo.
- Hardened systemd unit: non-root user, `ProtectSystem=strict`,
  `NoNewPrivileges=true`, `Restart=always`.
- `EnvironmentFile` (root-owned, 0600) rendered by ansible with **non-secrets
  only**: `ALERT_AGENT_PORT`, `ALERT_AGENT_SECRET_NAME`, `LLM_PROXY_URL`,
  `LLM_MODEL`, `MCP_URL`. The credentials (`llm_proxy_api_key`,
  `discord_webhook_url`) are fetched **at runtime by name** from Secrets
  Manager by `agent.py` (`_load_secrets`, via boto3) — they never land on
  disk. Requires `secretsmanager:GetSecretValue` on the grafana instance role
  (attached: `shared/iam.tf` → `module.secrets.read_policy_arns["ai"]`).
- Wire into `playbooks/site.yml` for `svc_grafana` + the shared-deploy sweep.
- Molecule scenario: converges **secretless** (empty secret name/model — the
  agent's fail-soft posture), then asserts code/venv/env/unit exist, the
  service is enabled + active, and a canned POST gets `200 accepted`.

The Grafana side (Valen does this, coordinate timing): a second contact point
(type webhook, URL `http://127.0.0.1:9099`) + notification policy fanning out
to both Discord and the webhook.

## Your verification slice

1. **Canned replay**: save a real webhook JSON (Grafana → contact point →
   "Test" button, or copy from journald), `curl -X POST` it at your local
   agent → Discord follow-up appears, two-line format, citations present.
2. **Fail-soft drill**: wrong API key on purpose → primary alert unaffected,
   no follow-up, exactly one WARNING in journald. Repeat with MCP stopped.
3. **Cooldown drill**: POST the same groupKey 5× in a minute → exactly one
   LLM call.
4. **Joint fire drill (with Person A + Valen)**: stop `maps.service` on
   staging via SSM → red Grafana alert in Discord → your blue follow-up
   within ~1 min naming maps/staging with cited values → restart → resolve.

## Working agreements

- Commits: conventional (`feat(alert-agent): …`), no AI co-author trailer,
  pull before push.
- If your commit touches docs, the repo's docs-sync hook will nudge you —
  follow it (`.claude/skills/docs-sync`).
- Day 1 you can build against nothing: receiver + proxy discovery need no MCP.
  Day 2 integrate against Person A's stub. Day 3 joint deploy + fire drill.
