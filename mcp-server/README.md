# procal-observability MCP server

An MCP (Model Context Protocol) server exposing procal's observability stack
as read-only tools for AI clients. Runs on the **grafana box** so every
backend is one localhost hop away. Consumers: engineers' Claude Code sessions
(over the VPN) and, later, the alert-agent's tool-calling loop
(`docs/alert-agent-runbook.md`).

## Current state (hand-built, 2026-07-15)

Deployed manually on the grafana box — the ansible role (`roles/mcp_server`)
is the next step and must reproduce exactly this:

- venv at `/opt/mcp-server/venv`, Python 3.10, deps per `requirements.txt`
- code at `/opt/mcp-server/` — the whole tree: `server.py` (entrypoint),
  `common.py` (mcp instance + secrets), `tools/` (one module per domain;
  importing a module registers its tools). This repo directory is the source
  of truth; deploys must copy ALL of it, not just server.py
- systemd unit `mcp-server.service`: runs as the system user `mcp`,
  `WorkingDirectory=/opt/mcp-server` (pydantic-settings stats `.env` in cwd —
  a cwd the user can't read crashes startup), `Restart=always`,
  `NoNewPrivileges`, `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`
- listens on `0.0.0.0:8088`, path `/mcp`, streamable-http transport
- network: SG rule "8088 from `staging_vpn_cidr`" (Terraform,
  `modules/network` → `grafana_mcp_from_vpn`)

## Tools

| Tool | Status | Backend |
|---|---|---|
| `query_loki` | live | `localhost:3100` |
| `query_mimir` | live | `localhost:9009/prometheus` — PromQL, instant or range; docstring teaches the Alloy metric allowlist |
| `search_tempo` + `get_trace` | live | `localhost:3200` — trace search (service / error_only / min_duration filters) + per-trace span breakdown |
| `list_active_alerts` | live | Grafana API `localhost:3000` — service account `mcp-server` (Viewer), token key `grafana_api_token` in the ai-sm secret |
| `get_aws_state` | live (needs IAM) | AWS EC2/ASG/RDS Describe in ap-southeast-3 via the **instance role** — no secret. Grant: the `grafana_aws_read` policy on `iam_grafana` (`shared/iam.tf`). Answers "is the box stopped vs crashed?" — pairs with `list_active_alerts`. |
| `get_pipeline_logs` | live | Bitbucket Pipelines API (same credentials as get_recent_deploys) — fetches a step's log tail; auto-picks the FAILED step when none named |
| `get_recent_deploys` | live | Bitbucket Pipelines API — Atlassian API token (scope `read:pipeline:bitbucket`, named `procal-mcp-server-pipelines-readonly`, owned by Valen's account; rotation = new token → `put-secret-value` on `group5-procal-ai-sm` → restart the service; secret JSON keys are exactly `atlassian_email` + `atlassian_api_token` — lowercase snake_case, case-sensitive, the convention for ALL keys in this secret). Credentials fetched at call time from Secrets Manager via the instance role — nothing on disk. Needs `secretsmanager:GetSecretValue` on the ai-sm ARN attached to `iam_grafana`. |

Every tool follows the same template (see `server.py`): docstring written as
instructions for a junior SRE (it IS the AI's interface — include real example
queries), one HTTP call with a timeout, reshape + truncate the response,
`truncated_to`-style honesty metadata, and **never raise** — all failures
return `{"error": "..."}` so a dead backend degrades one tool, not the server.
No mutating tools in v1.

## Client setup (Claude Code, on the VPN)

```bash
claude mcp add --transport http --scope user procal-observability \
  http://group5-procal-grafana.private.devopsinstitute.id:8088/mcp
```

## Smoke test

```bash
cd /opt/mcp-server && sudo -u mcp venv/bin/python test_client.py
# expect: tools: ['query_loki'] + 5 real grafana-server journal lines
```

Run after every deploy and every new tool.

## Auth

None on the endpoint in v1 — the VPN is the access boundary (the SG admits
only the VPN client CIDR, and the tools are read-only). Hardening ladder if
scope ever grows: bearer token on the server → per-user tokens → OAuth.
Deliberately not pre-built (aform lesson: don't build auth you don't need).
