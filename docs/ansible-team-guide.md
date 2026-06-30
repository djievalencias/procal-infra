# Procal Ansible — Team Guide

A complete, self-contained brief for the 3-person Ansible build. Read this top to
bottom; it tells you **what we're building, why, the contract you must follow, and
exactly what *you* own** with how to verify it.

- **Design (the "why"):** [`docs/superpowers/specs/2026-06-27-ansible-pipeline-redesign-design.md`](superpowers/specs/2026-06-27-ansible-pipeline-redesign-design.md)
- **Plan (the literal step-by-step code):** [`docs/superpowers/plans/2026-06-27-ansible-pipeline-redesign.md`](superpowers/plans/2026-06-27-ansible-pipeline-redesign.md)
- **App repos:** `~/Dev/maps-learner-5` (Next.js), `~/Dev/dora-learner-5` (FastAPI)

> **For your Claude:** open this file + the plan above, find your member section, and
> work your tasks. The plan has the exact code per task; this guide has the context,
> dependencies, and definition-of-done.

---

## 1. TL;DR

We provision + deploy the **maps** and **dora** apps with **one set of Ansible roles**,
consumed two ways:

- **staging** (single EC2, no load balancer) → **Ansible push**: a custom pipeline runs
  the playbook over AWS SSM against the live instances. Configured live, no image baking.
- **prod** (Auto Scaling Groups) → **Packer bake**: the same roles bake an immutable AMI,
  so a scaled-out / replaced instance comes up ready on its own.

`boots` is a **Lambda** and is **not part of this** at all.

---

## 2. Why this shape (the decisions, in plain terms)

- **The apps deploy build-once / deploy-many.** Their own repos build a tarball and
  publish it to `s3://group5-procal-artifacts/<app>/<sha>.tar.gz`, then trigger a deploy
  (we are building the thing that *receives* that deploy on the instance).
- **maps = Next.js (Node 20), port 5173.** **dora = FastAPI (Python 3.12), port 8000,
  health `/health`, and runs `alembic upgrade head` before every restart.**
- **Why staging is push but prod is baked:** a push pipeline can't configure an instance
  that an ASG launches by itself (no trigger fires on "instance born"). Prod uses ASGs, so
  prod instances must boot a ready image → **Packer**. Staging isn't an ASG, so **push** is
  fine there and saves us a build.
- **Why nginx on staging:** staging has no ALB, and the future iOS app hits dora directly.
  **iOS App Transport Security refuses plain HTTP**, so we need HTTPS on the box → nginx
  terminates TLS. Prod doesn't need nginx — the ALB terminates TLS there.
- **Why the cert is self-signed:** Let's Encrypt can't issue for `*.private.devopsinstitute.id`
  — DNS-01 validation happens over *public* DNS and that's a private Route53 zone. So nginx
  uses a **self-signed** cert; the iOS app trusts it (or adds an ATS exception).
- **Why SSM (not SSH):** the `community.aws.aws_ssm` connection reaches private instances
  with no SSH keys, no open port 22 — matching our SSM-only-admin posture.

---

## 3. Architecture

```
            ┌──────────────── ansible/  (ONE role set) ────────────────┐
            │   base · nginx · alloy · maps · dora · deploy             │
            └───────────────┬───────────────────────────┬──────────────┘
              staging (push)│                            │ prod (bake)
        ansible-playbook over│                           │ Packer runs the same
        aws_ssm + aws_ec2     │                          │ provision roles → AMI
        dynamic inventory     │                          │
                              ▼                           ▼
                 live staging EC2 (stock AMI)    prod ASG boots the baked AMI;
                 nginx :443 self-signed →         ALB fronts it; app pulled at
                 local app port; full             boot (current-sha from SSM) +
                 provision + deploy in place      pushed via aws_ssm for releases
```

Same roles, three execution contexts: **`aws_ssm`** (pipeline push), **`local`** (Packer
build), **`local`** (prod first-boot self-deploy).

---

## 4. Current state & prerequisites

- **staging + prod are currently destroyed** (we tore them down earlier; a prod RDS
  snapshot `group5-procal-prod-rds-final-snapshot` is retained). `shared` is up (VPC,
  Atlantis, OpenVPN, sonarqube/grafana/runner instances).
- **Live runs are blocked until:** shared/staging/prod are re-provisioned **and** the app
  repos publish artifacts to the bucket. Everything in this guide can be **built and
  lint/syntax-checked offline**; only the actual pipeline runs need live AWS.
- **The in-VPC runner exists:** Bitbucket self-hosted runner labelled `procalvpc` (the
  SonarQube steps already use it — SonarQube needs the private `$SONAR_HOST_URL`). Our
  Ansible push/deploy pipelines do **not** need it: the `community.aws.aws_ssm` connection
  reaches instances via the SSM API + the instance's outbound agent (no inbound VPC path),
  so they run on the **default Bitbucket cloud runner**.
- **Auth:** pipelines use OIDC → `arn:aws:iam::092201262369:role/learner-atlantis-role`
  (mentor-owned, can't be edited — if it lacks an SSM action we work around it, we don't
  edit it).

---

## 5. The shared contract (everyone codes against this)

Agree this in a 15-minute huddle before writing any role. Nothing here is yours to change
unilaterally — it's the interface between the workstreams.

| Thing | Value |
|---|---|
| Connection | `community.aws.aws_ssm` — no SSH, no keys, no port 22 |
| Inventory | `amazon.aws.aws_ec2`, grouped by `tag:service` + `tag:env`; runs use `--limit env_staging` / `env_prod` |
| Artifact | `s3://group5-procal-artifacts/<app>/<sha>.tar.gz` |
| Deploy entrypoint (baked) | `/opt/procal/pull-and-restart.sh <app> <sha>` |
| Per-app deploy hook | `/opt/procal/hooks/<app>.sh <release_dir>` (dora: `alembic upgrade head`; maps: none) |
| Release layout | `/opt/procal/<app>/releases/<sha>/` + `current` symlink |
| Version pointer | `SSM /group5-procal/<env>/<app>/current-sha` (deploy writes it; first-boot reads it) |
| systemd unit | `<app>.service`, `EnvironmentFile=/etc/procal/<app>.env` |
| Env files (written by Terraform user_data) | `/opt/procal/env` (env name) · `/etc/procal/<app>.env` (app keys) · `/etc/alloy/endpoints.env` |
| Runtimes / ports | maps → Node 20 :5173 · dora → Python 3.12 :8000 `/health` |
| Instance tags (set by Terraform) | `project=procal`, `service=<app>`, `env=<env>` |
| nginx | **staging-only**, **self-signed** TLS; gated `when: env == "staging"` |

---

## 6. The roles (what each does, where it runs)

| Role | Purpose | staging | prod bake | Owner |
|---|---|---|---|---|
| `base` | OS update, common pkgs (`curl unzip jq awscli ca-certificates`), **SSM agent**, `/opt/procal`, hardening | ✓ | ✓ | A |
| `deploy` | `pull-and-restart.sh` (download tarball → extract → run hook → symlink → write current-sha → restart) + first-boot self-deploy oneshot | ✓ | ✓ | A |
| `maps` | Node 20 + `maps.service` (`node server.js` :5173) | ✓ | ✓ | B |
| `nginx` | reverse proxy :443 self-signed → local app port | ✓ | ✕ (ALB) | B |
| `alloy` | Grafana Alloy → Loki/Mimir (logs + host metrics) | ✓ | ✓ | B |
| `dora` | Python 3.12 + `dora.service` (uvicorn :8000) + `dora.sh` hook (`alembic upgrade head`) | ✓ | ✓ | C |

---

## 7. Who does what — in detail

Three branches, separate role directories → no merge conflicts. **A pushes Tasks 1–2
first** (scaffold + deploy framework + the contract) — B and C are blocked until that
lands, because their roles plug into it.

### Member A — Dedrick · foundation, deploy framework, pipelines, Packer, Terraform glue

*Plan tasks: 1, 2, 7, 8, 9, 10, 11. Branch: `ansible/foundation`.*

You own the skeleton everyone builds on, the deploy mechanism the apps call, and all the
wiring (pipelines, Packer, Terraform). You're the integrator.

1. **Scaffold + inventory + base role** (plan Task 1). Create `ansible.cfg`,
   `requirements.yml` (`amazon.aws`, `community.aws`), the `aws_ec2` dynamic inventory
   (grouped by `service`/`env`), `group_vars/all.yml` (sets the `aws_ssm` connection +
   ports + bucket), the three playbooks (`site.yml` full, `deploy.yml` deploy-only,
   `bake.yml` provision-only), and the `base` role. **Publish the §5 contract** to the team
   here. *Done when:* `ansible-playbook --syntax-check` passes for all three playbooks and
   `ansible-lint roles/base` is clean.
2. **`deploy` role** (plan Task 2). Bake `/opt/procal/pull-and-restart.sh <app> <sha>`
   (download `s3://…/<app>/<sha>.tar.gz` → extract to `releases/<sha>` → run
   `/opt/procal/hooks/<app>.sh` if present → flip `current` symlink → write SSM
   `current-sha` → `systemctl restart <app>.service`) and a `procal-boot.service` oneshot
   that reads `current-sha` and self-deploys on a fresh ASG instance. Define the
   `/opt/procal/hooks/<app>.sh` convention C plugs into. *Done when:* `ansible-lint
   roles/deploy` clean + `shellcheck` clean on the script.
3. **staging-deploy pipeline** (plan Task 7). A `custom:` pipeline on the **default cloud
   runner** (the `aws_ssm` connection needs no VPC reachability), OIDC →
   learner-atlantis-role, that runs `ansible-playbook ... site.yml --limit
   env_staging` over SSM. *Done when:* YAML parses, no colon-space trap.
4. **Packer + prod-bake pipeline** (plan Task 8). `packer/app.pkr.hcl` runs `bake.yml`
   (provision roles only — no nginx/deploy-app) → tags `group5-procal-app` AMI; a
   `prod-bake` custom pipeline. *Done when:* `packer validate` passes.
5. **prod-deploy pipeline** (plan Task 9). A manual `custom:` pipeline that runs
   `deploy.yml --limit env_prod` over SSM (+ the baked first-boot handles new instances).
6. **Terraform glue** (plan Task 10). Instance **tags** `project/service/env`; instance
   IAM (`s3:GetObject` artifacts + `ssm:GetParameter/PutParameter` on
   `/group5-procal/*`); `user_data` writes `/opt/procal/env`, `/etc/procal/<app>.env`,
   `/etc/alloy/endpoints.env`; prod launch-template `image_id` ← baked AMI; staging stays
   stock Ubuntu. *Done when:* `terraform validate` + `fmt` clean. **Coordinate the
   `/etc/procal/dora.env` key list with C.**
7. **Runbook + CLAUDE.md** (plan Task 11).

### Member B — Sherly · maps runtime, nginx front door, observability

*Plan tasks: 4, 5, 6. Branch: `ansible/maps-nginx-alloy`. Prereq: A's Tasks 1–2 merged.*

1. **`maps` role** (plan Task 4). Install **Node 20** (NodeSource apt repo). Install
   `maps.service` → `ExecStart=/usr/bin/node /opt/procal/maps/current/server.js`,
   `Environment=PORT=5173 HOSTNAME=0.0.0.0`, `EnvironmentFile=-/etc/procal/maps.env`;
   enable but don't start. No deploy hook needed (Next.js standalone just runs). *Done
   when:* `ansible-lint roles/maps` clean; the unit passes `systemd-analyze verify` if you
   can run it.
2. **`nginx` role** (plan Task 5) — **staging-only**. Install nginx + openssl; generate a
   **self-signed** cert for `<service>-staging.private.devopsinstitute.id` (note in the
   role + runbook: the iOS app must trust this cert / add an ATS exception); template a
   server block: `listen 443 ssl` → `proxy_pass http://127.0.0.1:{{ app_ports[service] }}`.
   The role is gated `when: env == "staging"` in `site.yml` (A wired that). *Done when:*
   `ansible-lint roles/nginx` clean; `nginx -t` passes against the rendered config if you
   can run it.
3. **`alloy` role** (plan Task 6). Install Grafana Alloy (apt.grafana.com); `config.alloy`
   shipping journald → Loki and host metrics → Mimir, reading `LOKI_URL`/`MIMIR_URL`/
   `ENV`/`APP` from `/etc/alloy/endpoints.env` (written by Terraform) via `sys.env()`.
   *Done when:* `ansible-lint roles/alloy` clean. **Open item to confirm with the app
   authors:** do maps/dora expose a `/metrics` endpoint to scrape, or logs-only for now?

### Member C — Valencia · dora runtime, migrations, DB/event wiring

*Plan task: 3 (+ coordinate the dora env contract). Branch: `ansible/dora`. Prereq: A's Tasks 1–2 merged.*

1. **`dora` role** (plan Task 3). Install **Python 3.12** (deadsnakes PPA + venv). Install
   `dora.service` → `WorkingDirectory=/opt/procal/dora/current`,
   `Environment=PYTHONPATH=…/vendor`,
   `ExecStart=/usr/bin/python3.12 -m uvicorn app.main:app --host 0.0.0.0 --port 8000`,
   `EnvironmentFile=/etc/procal/dora.env`; enable but don't start.
2. **dora deploy hook** `/opt/procal/hooks/dora.sh` (drop into the path A defined in the
   `deploy` role — coordinate so you don't both edit one file). It runs **before restart**:
   `cd <release_dir>` → load `/etc/procal/dora.env` → `PYTHONPATH=vendor python3.12 -m
   alembic upgrade head`. This is the schema-first step.
3. **dora env contract.** Confirm the `/etc/procal/dora.env` keys from
   `~/Dev/dora-learner-5/.env.example` — `APP_ENV, MAPS_URL, RDS_HOST, RDS_SECRET_ARN,
   DB_SSL_CA, AWS_REGION, JWT_ALGORITHM, JWT_EXPIRE_MINUTES, SQS_QUEUE_URL, SNS_TOPIC_ARN,
   OUTBOX_POLL_INTERVAL` — and hand that list to **A** for the Terraform `user_data`
   injection. dora reads DB creds from `RDS_SECRET_ARN` itself (boto3) at runtime.
   *Done when:* `ansible-lint roles/dora` clean + `shellcheck` clean on `dora.sh`.

---

## 8. Build order & dependencies

```
huddle: agree §5 contract
        │
A: Task 1 (scaffold+base) → Task 2 (deploy)   ── push first, UNBLOCKS B & C
        │
        ├──► B: maps + nginx + alloy ─┐
        └──► C: dora + dora.sh hook  ─┴──► A: pipelines (7,9) + Packer (8) + Terraform (10) + docs (11)
```

- Only **A** edits `playbooks/*.yml`. B and C add their own role dirs.
- The one shared file is the per-app hook under `roles/deploy/` — A defines the convention,
  C drops `dora.sh`. Coordinate the path.

---

## 9. Local testing (no live AWS needed)

```bash
cd ansible
ansible-galaxy collection install -r requirements.yml
ansible-lint roles/<yourrole>                 # style + correctness
ansible-playbook --syntax-check playbooks/site.yml playbooks/deploy.yml playbooks/bake.yml
shellcheck roles/deploy/files/pull-and-restart.sh roles/dora/files/hooks/dora.sh
packer validate packer/app.pkr.hcl            # A only
```
A `--check` (dry-run) against live staging is the PR gate **once staging exists**. Until
then, lint + syntax-check + shellcheck are your gates. **Do not run live `aws_ssm`
playbooks or Packer bakes locally** — those go through the pipeline (A drives them).

---

## 10. Running the pipelines (A, once everything's merged + envs exist)

| Pipeline (custom) | What it does |
|---|---|
| `staging-deploy` | `ansible-playbook site.yml --limit env_staging` over SSM — full provision + deploy on live staging |
| `prod-bake` | Packer builds the `group5-procal-app` AMI from `bake.yml` (provision roles) |
| `prod-deploy` (manual) | `deploy.yml --limit env_prod` over SSM + bumps `current-sha`; new ASG instances self-deploy at boot |

---

## 11. Conventions (from `CLAUDE.md`)

- Conventional Commits (`feat:`/`fix:`/`docs:`/`pipeline:`/…). **No `Co-Authored-By`
  trailer.** Sentence case.
- One branch per workstream; pull before you push.
- `terraform fmt -recursive` before committing any `.tf`.
- This is real shared infra — lint/syntax-check/dry-run/validate are safe; live runs are
  gated and run by A via the pipeline.

---

## 12. Open questions / risks

1. **Does `learner-atlantis-role` carry `ssm:StartSession`/`SendCommand` + `ec2:DescribeInstances`?**
   It's mentor-owned (can't edit). Confirm; if not, work around on the runner side. (A)
2. **`aws_ssm` connection S3 transfer bucket/prefix + matching IAM** — verify against the
   plugin's requirements. (A, Task 10)
3. **Self-signed cert lifecycle** — regen on hostname change; how the iOS app trusts it
   (ATS exception vs device profile). (B + app team)
4. **Metrics scraping** — do maps/dora expose `/metrics`, or logs-only for now? (B + app team)
5. Live end-to-end needs shared/staging/prod re-provisioned + the app repos publishing
   artifacts.

---

## 13. References

- Spec: `docs/superpowers/specs/2026-06-27-ansible-pipeline-redesign-design.md`
- Plan (exact code per task): `docs/superpowers/plans/2026-06-27-ansible-pipeline-redesign.md`
- App deploy model: memory note `procal-app-deployment-model`; app repos `~/Dev/maps-learner-5`, `~/Dev/dora-learner-5`
- Repo invariants: `CLAUDE.md`
