# Spec 1 — Packer + Ansible foundation + maps/dora golden AMI (binary-from-S3, immutable)

- **Date:** 2026-06-27 (rev 2 — incorporates app-delivery + redeploy decisions)
- **Status:** Draft — design approved in brainstorming; pending final spec review.
- **Owner:** Dedrick (network/shared/CI)
- **Related:** first of three planned specs (see _Out of scope / decomposition_).

## ⚠️ Charter reversal (read first)

`CLAUDE.md` declares v2 **"Terraform-only — No Ansible, no Packer, no baked
AMIs."** This spec **deliberately reverses that** for the maps/dora app
instances (Packer-baked golden AMI provisioned by Ansible). Explicit, recorded
decision; needs team/mentor sign-off, and `CLAUDE.md` must be updated if accepted.

## Goal

Replace boot-time bash for the **maps/dora** app instances with **one** immutable,
Packer-baked Ubuntu **"app-platform" AMI** provisioned by **Ansible**. The apps
ship as **binaries in the existing `group5-procal-artifacts` S3 bucket** (built by
their own repos) and are **pulled at boot**.

Principle: **bake the platform, pull the app.** Secrets, app code, and env-specific
config are **never baked**.

## Key decisions (from brainstorming)

1. **One image, promoted — not per-environment.** The *same* `group5-procal-app`
   AMI runs in staging **and** prod; env differences are injected at boot. (Ship
   the exact artifact you tested — the reason for choosing Packer at all.)
2. **maps + dora share the one app-platform AMI** (both are self-contained
   binaries on Ubuntu), parameterized by *which* binary to fetch. Split into two
   images only if their runtime deps genuinely diverge.
3. **boots is OUT of scope — it's a Lambda** (`academytools/boots-learner-5`). Its
   delivery is `lambda:UpdateFunctionCode` (already permitted by the ci-oidc boots
   deploy role). No AMI, no Ansible. ⚠️ `iam_boots` currently has an EC2 *instance
   profile* — **vestigial for a Lambda**; boots needs a Lambda *execution role*.
   Track + fix separately.
4. **Redeploy model = immutable ASG instance refresh.** A new binary version →
   bump the version pointer (SSM param / launch template) → **ASG instance
   refresh**; old instances drain. Rollback = previous launch-template version.
   (Staging is a single EC2 — its equivalent is an instance replace.)
5. **Per-env config injected at boot** (SSM / user_data / Secrets Manager /
   tfvars), never baked.
6. **Monorepo + Alloy:** Terraform, Packer, and Ansible live in one repo
   (`procal-infra`) with path-scoped CI (`build-app-ami` on `packer/`+`ansible/`;
   Atlantis plans on `*.tf`). Observability uses **Grafana Alloy** → Loki/Mimir on
   the shared grafana host (Spec 2), **not** CloudWatch.

## Procal app landscape

| | **maps** | **dora** | **boots** |
|---|---|---|---|
| Repo (to build) | maps (new) | dora (new) | `academytools/boots-learner-5` |
| Delivery | **binary → S3** | **binary → S3** | **Lambda code update** |
| Compute | staging EC2 + prod ASG | staging EC2 + prod ASG | **Lambda** |
| Front door | **public ALB** (`group5-procal.*` + `-api` SAN) | **internal ALB** (`intalb`) | event-driven |
| Data deps | calls dora | **RDS (postgres)** + dora DB secret | — |
| Trigger | public HTTP | from maps via internal ALB | SQS `boots-notifications` ← SNS `domain-events`; SMTP out |
| Instance IAM | `iam_maps`: s3 + ssm | `iam_dora`: s3 + secret + sqs + ssm | `iam_boots` (vestigial profile) |

Flow: `internet → public ALB → maps → internal ALB → dora → RDS`; separately
`domain-events SNS → boots-notifications SQS → boots Lambda → SMTP`.

## App repos + delivery contract (the only coupling)

This repo owns the **contract**; the app repos honor it.

- **maps / dora repos:** build binary → push to
  `s3://group5-procal-artifacts/<app>/<version>/<app>` (+ a `sha256`), then update
  the SSM version pointer for the target env.
- **boots repo:** build → `aws lambda update-function-code` (no S3, no AMI).
- **Version pointer:** `SSM /group5-procal/<env>/<app>/version` holds the current
  version. Instances read it at boot, fetch that S3 key, run it. Version string is
  an immutable identifier (git tag / semver / build number — Open Q3).

## Repo layout (new in procal-infra)

```
packer/
  app.pkr.hcl            # amazon-ebs (Ubuntu) + ansible provisioner; tags role=app, built=<git-sha>
ansible/
  ansible.cfg
  requirements.yml       # optional (e.g. amazon.aws)
  playbooks/app.yml      # roles: base, alloy, app-runtime, app-launcher
  roles/{base,alloy,app-runtime,app-launcher}/
```

No `inventory/` — Packer's `ansible` provisioner generates a one-host inventory
against the throwaway build instance.

## Role responsibilities

| Role | `tasks/` | `templates/` | `defaults/` |
|---|---|---|---|
| `base` (OS-aware) | apt update/upgrade, common pkgs, hardening, timezone | — | package list |
| `alloy` | install Grafana Alloy; ship journald→Loki + host/app metrics→Mimir | `config.alloy.j2` | (endpoints injected, not baked) |
| `app-runtime` | runtime deps (likely minimal — see Open Q1) | — | runtime ver |
| `app-launcher` | drop unit + fetch script, daemon-reload, enable (don't start) | `app.service.j2`, `fetch-app.sh.j2` | artifacts bucket |

`fetch-app.sh` (baked): read `APP`+env from `/etc/app/env`, read **version from
SSM**, pull `s3://…/<app>/<version>/<app>` via the instance role, install, start
the unit. Same AMI serves maps & dora, staging & prod.

## Terraform & IAM changes

1. **AMI selection** — `modules/instance` + `modules/service-asg`: self-owned
   `group5-procal-app` lookup (`owners=["self"]`, `tag:role=app`, `most_recent`),
   gated by an optional `var.ami_id` override (same id promoted staging→prod; stock
   Ubuntu fallback so configs plan before the first bake).
2. **App instance role** (via `modules/instance-iam`) — add customer-managed
   policies: `s3:GetObject` on `…/group5-procal-artifacts/<app>/*` (read mirror of
   the deploy role's `PutObject`) **and** `ssm:GetParameter` on
   `/group5-procal/<env>/<app>/*`. Boundary-compliant + customer-managed.
3. **`user_data` shrinks** to: write `/etc/app/env` (`APP`, env), enable the unit.
4. **SSM Parameter** `/group5-procal/<env>/<app>/version` — created in Terraform
   (initial value), updated by the app pipeline on each release.

## Data flow

- **Boot:** instance from baked AMI → `fetch-app.sh` reads version from SSM →
  pulls binary from S3 via instance role → `systemctl start app`.
- **Deploy (new version):** app pipeline pushes binary to S3 + updates the SSM
  version param + triggers an **ASG instance refresh** → new instances pull the new
  version, old drain. (Staging: instance replace.)

## Per-env config injection (the "no per-env image" mechanism)

| Difference | Source |
|---|---|
| env name, log level | `user_data` → `/etc/app/env` |
| app version | SSM `/group5-procal/<env>/<app>/version` |
| RDS endpoint + creds | Secrets Manager (dora) |
| Loki/Mimir endpoints (Alloy) | `user_data` → `/etc/alloy/endpoints.env` (backend = Spec 2) |
| SNS/SQS ARNs, bucket | Terraform → user_data / SSM |
| instance size, ASG min/max | per-env `*.auto.tfvars` |
| ALB / target group / cert | per-env Terraform edge |

## Build pipeline & IAM

- **Build identity (decided):** the bake runs in CI via OIDC → **`learner-atlantis-role`**
  — the same broad role Terraform/Atlantis uses. **No separate build role** (simplicity
  over least-privilege; the blast-radius trade-off is accepted and recorded). The role
  can't be edited, so any missing Packer-default action (`CreateKeyPair`/`CreateSecurityGroup`)
  is worked around on the Packer side (pre-created SG, or SSM connection).
- **Productionized:** Bitbucket **`build-app-ami` custom pipeline** (manual or on
  `packer/`+`ansible/` change), `oidc: true` → `learner-atlantis-role`. AMIs are
  versioned, tagged, immutable.
- **Pilot:** an optional local `packer build` validates the template/playbook mechanics,
  but under the boundaried SSO identity it may be `AccessDenied` — the real bake is the
  pipeline. Feasibility is confirmed by the first `build-app-ami` run.
- **Promotion:** the *same AMI id* flows staging → prod (TF var / SSM).

## AMI lifecycle

Tag + version (`built=<git-sha>`). Rollout: new platform AMI → ASG instance
refresh; staging → Terraform replace. Old AMIs/snapshots: periodic
deregister+delete (later scheduled job, not Spec 1).

## Testing & gates

`packer fmt`+`validate`, `ansible-lint`+`--syntax-check`, added to the PR pipeline.
Module `terraform test` still applies; add checks that the AMI data source resolves,
the `var.ami_id` override works, and the SSM version param/IAM wire up.

## Open questions (resolve during planning)

1. **App runtime** — "binary in S3" implies a self-contained compiled binary
   (Go/Rust?) → `app-runtime` likely near-empty. Confirm when the app repos exist.
2. **Build-IAM** — confirm `learner-atlantis-role` carries the bake actions (incl.
   Packer defaults `CreateKeyPair`/`CreateSecurityGroup`); work around any gap on the
   Packer side since the role can't be edited. No separate build role.
3. **Version string scheme** — git tag / semver / build number; must be agreed with
   the (not-yet-created) maps/dora repos so the contract matches.
4. **boots Lambda IAM** — replace the vestigial `iam_boots` instance profile with a
   proper Lambda execution role (tracked separately, not Spec 1).
5. **Loki/Mimir endpoints** — the Alloy targets depend on **Spec 2** (the grafana
   host running Loki/Mimir). Injected via `user_data`, defaulted to a
   `*.private.devopsinstitute.id` convention; Alloy retries harmlessly until the
   backend exists. Confirm the real URLs/ports when Spec 2 lands.

## Out of scope / decomposition

- **boots** — Lambda; its own `update-function-code` deploy path, not this spec.
- **Spec 2** — sonarqube, grafana, bitbucket-runner (off-the-shelf + stateful
  externalization).
- **Spec 3** — atlantis, openvpn (secrets/cert/PKI hybrid; AL2023 base).

Specs 2 & 3 reuse this foundation (`base`/`agents`, build pipeline, build-IAM).

## Success criteria

- `packer build` produces one tagged, self-owned `group5-procal-app` AMI.
- The *same* AMI runs in staging and prod; the instance reads its version from SSM
  and pulls the matching binary from S3 and runs it under systemd.
- A version bump triggers an ASG instance refresh (immutable redeploy) with
  rollback via the previous launch template.
- PR pipeline gates `packer/` + `ansible/`.
- Stock-Ubuntu fallback keeps configs planning before the first bake.
