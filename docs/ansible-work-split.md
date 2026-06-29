# Ansible work split — procal app-platform AMI (3 members)

> **For each member's Claude:** read this file top-to-bottom, then your assigned
> workstream. Background context lives in `docs/superpowers/specs/2026-06-27-packer-ansible-app-ami-design.md`
> and `docs/superpowers/plans/2026-06-27-packer-ansible-app-ami.md`. The **real
> deploy model** (which this doc is built on, and which supersedes the
> "single binary / instance-refresh" wording in those older docs) was read from the
> app repos `~/Dev/maps-learner-5` and `~/Dev/dora-learner-5`.

## What we're building (1 minute)

A Packer-baked Ubuntu AMI (provisioned by Ansible) that the maps/dora EC2/ASG
instances boot from. The AMI bakes the **runtimes + a deploy mechanism**; the app
itself is pulled at deploy time. We do NOT bake app code.

## The real deploy model (this is the contract we must match)

The app repos already ship like this (build-once / deploy-many):

```
app main branch → publishes  s3://group5-procal-artifacts/<app>/<sha>.tar.gz
git tag staging-*/prod-*      → aws ssm send-command (AWS-RunShellScript)
                                  targets: tag:service=<app>, tag:env=<env>
                                  runs:    /opt/procal/pull-and-restart.sh <app> <sha>
```

- **maps** = Next.js 15 standalone → `node server.js`, port **5173**. Tarball is `.next/standalone` + static + public.
- **dora** = FastAPI → `uvicorn app.main:app`, port **8000**, health `GET /health`. Tarball is `app/ alembic/ alembic.ini vendor/`. **Runs `alembic upgrade head` on the box before restart.**

So the AMI must provide: **Node 20 + Python 3.12**, the **SSM agent**, and
**`/opt/procal/pull-and-restart.sh`** + per-app systemd units. Deploys are
**in-place SSM pull-and-restart** (not ASG instance refresh).

## Shared contract — agree this BEFORE coding (15-min huddle)

| Thing | Value |
|---|---|
| Artifact in S3 | `s3://group5-procal-artifacts/<app>/<sha>.tar.gz` |
| Deploy entrypoint (baked) | `/opt/procal/pull-and-restart.sh <app> <sha>` |
| Per-app deploy hook | `/opt/procal/hooks/<app>.sh <release_dir>` (dora: `alembic upgrade head`; maps: none) |
| Release layout | `/opt/procal/<app>/releases/<sha>/` + `current` symlink |
| systemd unit | `<app>.service` (loads `EnvironmentFile=/etc/procal/<app>.env`) |
| Runtimes | maps → Node 20 · dora → Python 3.12 |
| Ports | maps 5173 · dora 8000 (`/health`) |
| Env file (written by Terraform user_data) | `/etc/procal/<app>.env` (keys from each app's `.env.example`) |
| Instance tags (set by Terraform) | `service=<app>`, `env=<env>` — SSM targets by these |
| New-instance bridge | `pull-and-restart.sh` writes SHA to SSM `/group5-procal/<env>/<app>/current-sha`; a boot oneshot reads it and self-deploys (so ASG scale-out gets the running version) |
| Alloy endpoints | `/etc/alloy/endpoints.env` (`ENV,APP,LOKI_URL,MIMIR_URL`) |

**Decisions to confirm in the huddle:**
1. **One AMI with both runtimes** (Node + Python), all roles applied; each instance
   enables only its own `<app>.service` (via user_data, keyed off the `service` tag).
   Simplest, keeps "one image." Alternative: per-app AMIs — only if image size matters.
2. Env-file keys per app come straight from `~/Dev/<app>-learner-5/.env.example`.

## Workstreams

### A — Foundation & deploy mechanism  (suggested: Dedrick)

Owns the shared platform + the deploy framework + integration. **Unblocks B & C —
publish the contract + push the scaffold first.**

- **Files:** `ansible/ansible.cfg`, `ansible/.ansible-lint`, `ansible/playbooks/app.yml`,
  `roles/base/**`, `roles/deploy/**`.
- **base role:** apt update/upgrade; common pkgs (`curl unzip jq awscli ca-certificates`);
  **ensure the SSM agent is installed + enabled** (deploys depend on it); `/opt/procal` dir; SSH-password-off hardening.
- **deploy role:** bake **`/opt/procal/pull-and-restart.sh`** — download the
  `<app>/<sha>.tar.gz`, extract to `releases/<sha>/`, run `/opt/procal/hooks/<app>.sh`
  if present, flip the `current` symlink, write the SHA to SSM `current-sha`,
  `systemctl restart <app>.service`. Plus a **boot oneshot** (`procal-bootstrap.service`)
  that reads `current-sha` from SSM and self-deploys on a fresh instance.
- **Owns** `playbooks/app.yml` (role order: `base → deploy → alloy → maps → dora`) and
  the final `ansible-playbook --syntax-check`.
- **Done when:** `ansible-lint roles/base roles/deploy` clean; `--syntax-check` passes
  with all roles present; `shellcheck` clean on `pull-and-restart.sh`.
- **Branch:** `ansible/base-deploy`.

### B — maps runtime + observability  (suggested: Sherly)

- **Files:** `roles/maps/**`, `roles/alloy/**`.
- **maps role:** install **Node 20** (NodeSource apt repo); install `maps.service`
  systemd unit → `ExecStart=/usr/bin/node /opt/procal/maps/current/server.js`,
  `Environment=PORT=5173 HOSTNAME=0.0.0.0`, `EnvironmentFile=/etc/procal/maps.env`,
  `User=app`; enable (don't start). No deploy hook needed (Next standalone just runs).
- **alloy role:** install Grafana Alloy (apt.grafana.com); `config.alloy` shipping
  journald → Loki and host metrics → Mimir; systemd drop-in loading
  `/etc/alloy/endpoints.env`. (Confirm with app authors whether maps/dora expose a
  `/metrics` endpoint to scrape; if not, logs only for now.)
- **Consumes:** `base` (curl/ca-certs); the contract's release layout + env-file path.
- **Done when:** `ansible-lint roles/maps roles/alloy` clean; `maps.service` unit
  validates (`systemd-analyze verify` if available); `alloy fmt`/`validate` clean.
- **Branch:** `ansible/maps-alloy`.

### C — dora runtime + migrations + DB/event wiring  (suggested: Valencia)

Owns the dora-specific runtime, the schema-first migration step, and the secret/SQS/SNS
env wiring (matches her secrets/RDS Terraform ownership).

- **Files:** `roles/dora/**`, `roles/deploy/files/hooks/dora.sh` (or templated under the
  `deploy` role — coordinate the path with A so you don't both edit one file).
- **dora role:** install **Python 3.12** (`python3.12` + venv tooling); install
  `dora.service` → `ExecStart=/usr/bin/python3.12 -m uvicorn app.main:app --host 0.0.0.0
  --port 8000`, `WorkingDirectory=/opt/procal/dora/current`,
  `Environment=PYTHONPATH=/opt/procal/dora/current/vendor`,
  `EnvironmentFile=/etc/procal/dora.env`, `User=app`; enable (don't start).
- **dora deploy hook** `/opt/procal/hooks/dora.sh`: `cd <release_dir>` then
  `PYTHONPATH=vendor python3.12 -m alembic upgrade head` (schema-first, before restart;
  DB creds come from `/etc/procal/dora.env` → `RDS_SECRET_ARN`/`RDS_HOST`).
- **Env contract:** confirm dora's `/etc/procal/dora.env` keys from
  `~/Dev/dora-learner-5/.env.example` (`APP_ENV, MAPS_URL, RDS_HOST, RDS_SECRET_ARN,
  DB_SSL_CA, AWS_REGION, JWT_*, SQS_QUEUE_URL, SNS_TOPIC_ARN, OUTBOX_POLL_INTERVAL`) and
  hand that list to whoever writes the Terraform user_data injection.
- **Consumes:** `base` (jq/awscli), the release layout, the `deploy` hook convention from A.
- **Done when:** `ansible-lint roles/dora` clean; `dora.service` unit validates;
  `shellcheck` clean on `dora.sh`.
- **Branch:** `ansible/dora`.

## Sequencing & merge hygiene

```
A: contract + scaffold + base + deploy  ──┬──►  B: maps + alloy  ──┐
   (push first — unblocks)                └──►  C: dora + hook    ─┴──►  A: wire playbook +
                                                                          full syntax-check
```

- One branch per workstream; each owns separate role dirs → no merge conflicts.
- Only A edits `playbooks/app.yml`. The one shared touch-point is the per-app hook path
  under `roles/deploy/` — A defines the convention, C drops `dora.sh` into it (coordinate).
- Nobody can fully integration-test until the **pilot bake** — so the contract is the
  safety net. Local gates: `ansible-lint`, `ansible-playbook --syntax-check`, `shellcheck`.

## Conventions

Per `CLAUDE.md`: Conventional Commits, **no `Co-Authored-By` trailer**, sentence-case.
This is real shared infra — `validate`/`lint`/`--syntax-check` are safe; the actual
bake (live AWS) is gated, run by A via the pipeline. boots is out of scope (it's a Lambda).

## Note: this revises the plan

This doc reflects the **real** deploy model. The spec/plan Tasks 2–4 (and their
"single binary / ASG instance refresh / SSM version param as deploy trigger" wording)
are superseded by the contract above and need a reconcile pass — track separately.
