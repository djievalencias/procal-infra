# Ansible work split — staging push · prod Packer (3 members)

> **For each member's Claude:** read this, then the design + plan it points to.
> Design: `docs/superpowers/specs/2026-06-27-ansible-pipeline-redesign-design.md`.
> Full step-by-step plan (with your tasks): `docs/superpowers/plans/2026-06-27-ansible-pipeline-redesign.md`.
> App deploy facts: the memory note `procal-app-deployment-model`, and the app repos
> `~/Dev/maps-learner-5` (Next.js) + `~/Dev/dora-learner-5` (FastAPI).

## The model in one breath

One set of Ansible roles (`base nginx alloy maps dora deploy`), consumed two ways:
- **staging** (single EC2, no ALB) → **push**: a custom pipeline runs the playbook over
  `community.aws.aws_ssm` against the live instances (aws_ec2 dynamic inventory). nginx
  fronts it with **self-signed** TLS (iOS ATS needs HTTPS; Let's Encrypt can't validate
  the private Route53 zone).
- **prod** (ASGs) → **Packer bake** of the same provision roles (no nginx — the ALB
  fronts prod); app pulled at boot + pushed via `aws_ssm`.

boots is a Lambda — not in any of this.

## Shared contract — agree before coding (15-min huddle)

| Thing | Value |
|---|---|
| Connection | `community.aws.aws_ssm` (no SSH/keys/port 22) |
| Inventory | `amazon.aws.aws_ec2`, grouped by `tag:service` + `tag:env`; `--limit env_staging`/`env_prod` |
| Artifact | `s3://group5-procal-artifacts/<app>/<sha>.tar.gz` |
| Deploy entrypoint (baked) | `/opt/procal/pull-and-restart.sh <app> <sha>` → per-app hook `/opt/procal/hooks/<app>.sh` |
| Release layout | `/opt/procal/<app>/releases/<sha>/` + `current` symlink |
| Version pointer | `SSM /group5-procal/<env>/<app>/current-sha` (deploy writes it; boot reads it) |
| systemd unit | `<app>.service`, `EnvironmentFile=/etc/procal/<app>.env` |
| Env files (Terraform user_data) | `/etc/procal/<app>.env` + `/etc/alloy/endpoints.env` + `/opt/procal/env` |
| Runtimes / ports | maps → Node 20 :5173 · dora → Python 3.12 :8000 `/health` |
| Instance tags (Terraform) | `project=procal`, `service=<app>`, `env=<env>` |
| nginx | staging-only, self-signed; gated `when: env == "staging"` |

## Workstreams (map to the plan's tasks)

**A — Dedrick** (plan Tasks 1, 2, 7, 8, 9, 10, 11): scaffold + inventory + `aws_ssm`
config + `base` role; the `deploy` role (`pull-and-restart.sh`, boot self-deploy,
`current-sha`); the three custom pipelines (`staging-deploy`, `prod-bake`, `prod-deploy`);
the Packer template; the Terraform glue (tags, IAM, env files, prod AMI pointer); runbook
+ CLAUDE.md. **Push Tasks 1–2 first to unblock B & C.**

**B — Sherly** (plan Tasks 4, 5, 6): `maps` role (Node 20 + `maps.service`); `nginx`
role (staging self-signed TLS reverse proxy → local app port); `alloy` role (Grafana
Alloy → Loki/Mimir).

**C — Valencia** (plan Task 3): `dora` role (Python 3.12 + `dora.service` uvicorn) + the
`dora.sh` deploy hook (`alembic upgrade head` before restart) + confirm the
`/etc/procal/dora.env` key list from `~/Dev/dora-learner-5/.env.example` and hand it to
A for the Terraform user_data injection.

## Sequencing & hygiene

```
A: scaffold + base + deploy (push first)  ──┬──► B: maps + nginx + alloy ──┐
                                            └──► C: dora + alembic hook   ─┴──► A: pipelines,
                                                                                packer, terraform,
                                                                                playbook integration
```
One branch per workstream; separate role dirs → no merge conflicts. The only shared
touch-point is the `/opt/procal/hooks/<app>.sh` convention (A defines it in `deploy`,
C drops `dora.sh` — coordinate the path). Local gates: `ansible-lint`,
`ansible-playbook --syntax-check`, `--check` dry-run against staging, `shellcheck`.

## Conventions

Per `CLAUDE.md`: Conventional Commits, **no `Co-Authored-By`**, sentence case. Lint/
syntax-check/dry-run are safe; live `aws_ssm` runs + Packer bakes are gated — A runs
them via the pipeline.
