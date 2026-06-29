# Spec 1 — Packer + Ansible foundation + maps/dora golden AMI

- **Date:** 2026-06-27
- **Status:** Draft — design approved in brainstorming; pending spec review.
- **Owner:** Dedrick (network/shared/CI)
- **Related:** this is the first of three planned specs (see _Decomposition_).

## ⚠️ Charter reversal (read first)

`CLAUDE.md` declares v2 **"Terraform-only — No Ansible, no Packer, no baked
AMIs — instances boot a stock AMI + cloud-init `user_data`."** This spec
**deliberately reverses that** for the app instances: it adopts Packer-baked
golden AMIs, provisioned by Ansible. This is an explicit, recorded decision and
needs team/mentor sign-off before implementation, since it changes a core v2
invariant. (If accepted, `CLAUDE.md` must be updated accordingly.)

## Goal

Replace boot-time bash provisioning for the **maps/dora** app instances with
immutable, Packer-baked Ubuntu **"platform" AMIs** provisioned by **Ansible**.
The app itself ships as a **binary artifact in the existing
`group5-procal-artifacts` S3 bucket** (pushed by each app's own repo/pipeline)
and is **pulled at boot** by the instance — keeping the infra repo and the app
repos cleanly separated.

Principle: **bake the platform, pull the app.** Secrets and app code are never
baked into the AMI.

## Scope

**In (Spec 1):**

- Packer + Ansible **foundation**: project layout, an **OS-aware `base` role**,
  an `agents` role, the build pipeline, and the **build-IAM** question.
- The **maps/dora app platform image** (`app-runtime` + `app-launcher` roles).
- Terraform changes to `modules/instance` + `modules/service-asg` to consume the
  baked AMI (overridable, with a stock-Ubuntu fallback).
- App instance IAM: `s3:GetObject` on `arn:aws:s3:::group5-procal-artifacts/<app>/*`.

**Out (future specs):**

- **Spec 2** — `sonarqube`, `grafana`, `bitbucket-runner` (off-the-shelf
  services + stateful-state externalization: RDS for Sonar, dashboards-as-code
  for Grafana).
- **Spec 3** — `atlantis`, `openvpn` (per-boot secrets/TLS-cert/PKI hybrid; the
  **AL2023 base**; the Atlantis self-rebuild loop).

## Repo layout (new)

```
packer/
  app.pkr.hcl            # amazon-ebs builder (Ubuntu base) + ansible provisioner;
                         # tags AMI: role=app, built=<git-sha>, name=group5-procal-app
ansible/
  ansible.cfg            # roles path, lint settings
  requirements.yml       # external collections (e.g. amazon.aws) — optional
  playbooks/
    app.yml              # hosts: all → roles [base, agents, app-runtime, app-launcher]
  roles/
    base/                # OS-aware: apt update/upgrade, hardening, timezone, common pkgs
    agents/              # CloudWatch agent (+ confirm SSM agent present)
    app-runtime/         # runtime deps for the binary (likely minimal — see Open Q1)
    app-launcher/        # systemd app.service + fetch-app.sh (S3 pull → install → start)
```

No `inventory/` — Packer's `ansible` provisioner generates a one-host inventory
against the throwaway build instance. (Inventory only matters for a push/
control-node model, which is explicitly not used.)

## Role responsibilities

| Role | `tasks/main.yml` | `templates/` | `handlers/` | `defaults/` |
|---|---|---|---|---|
| `base` | OS-detect (`ansible_os_family`), apt update/upgrade, common pkgs, hardening, timezone | — | — | package list |
| `agents` | install + enable CloudWatch agent | `cloudwatch-agent.json.j2` | restart agent | log group names |
| `app-runtime` | install binary's runtime deps (libc/certs if self-contained) | — | — | runtime ver |
| `app-launcher` | drop unit + fetch script, `daemon-reload`, enable (don't start) | `app.service.j2`, `fetch-app.sh.j2` | reload systemd | artifacts bucket, default app |

`app-launcher` is the heart: `fetch-app.sh` pulls
`s3://group5-procal-artifacts/<app>/<version>` via the instance role and runs it
under `app.service`. `<app>`/`<version>` come from boot-time `user_data`, not the AMI.

## Terraform & IAM changes

1. **AMI selection** — in `modules/instance` and `modules/service-asg`, replace
   the Canonical-Ubuntu `data "aws_ami"` with a **self-owned** lookup
   (`owners = ["self"]`, filter `tag:role = app`, `most_recent = true`), gated by
   an optional `var.ami_id` override so configs still plan before the first bake.
2. **App instance role** (via `modules/instance-iam`) — add a customer-managed
   policy granting `s3:GetObject` on `…/group5-procal-artifacts/<app>/*`. This is
   the **read mirror** of the deploy role's existing `PutObject` in
   `modules/ci-oidc`. Boundary-compliant + customer-managed (hard rule).
3. **`user_data` shrinks** to a few lines: write `/etc/app/env`
   (`APP=maps`, `VERSION=x.y.z`, env) and start the unit.

## Data flow (boot)

1. App CI (separate repo) builds the binary → pushes to
   `s3://group5-procal-artifacts/<app>/<version>` (deploy role — already permitted).
2. Packer (this repo) bakes the platform AMI via Ansible → registered/tagged as
   `group5-procal-app-<sha>`.
3. Terraform launches the instance/ASG from the baked AMI; `user_data` passes
   `APP`/`VERSION`/env.
4. Boot: `fetch-app.sh` reads the config, downloads the binary from S3 via the
   instance role, installs it, `systemctl start app`.
5. New release → re-fetch on the fleet, or (immutable-strict) bump `VERSION` in
   Terraform → ASG **instance refresh**.

## Build pipeline & IAM (the key feasibility item)

- **Pilot:** run `packer build` **locally** to prove the pipeline end-to-end.
- **Productionized:** a Bitbucket **`build-app-ami` custom pipeline** (manual, or
  triggered on `packer/`+`ansible/` changes) via OIDC. AMIs are versioned,
  tagged, immutable artifacts.
- **⚠️ Build-IAM under the learner boundary** — baking needs
  `ec2:RunInstances`, `ec2:CreateImage`, `ec2:CreateSnapshot`,
  `ec2:CreateTags`, terminate, etc. The SSO identity / boundaried roles may not
  allow these. **Validate this before committing** — likely build via
  `learner-atlantis-role` or a dedicated build role. This is the #1 risk.

## AMI lifecycle

Tag + version AMIs (`built=<git-sha>`). Rollout: new AMI → ASG **instance
refresh**; staging single instance → Terraform replace (AMI change is ForceNew).
Old AMIs/snapshots need periodic cleanup (a scheduled deregister+delete job —
note as later work, not Spec 1).

## Testing & gates

- `packer fmt` + `packer validate`; `ansible-lint` + `--syntax-check`.
- Add both to the PR pipeline alongside the existing fmt/validate/test/tflint/trivy.
- Existing module `terraform test` still applies; add a check that the AMI data
  source resolves (and that the `var.ami_id` override path works).

## Open questions (resolve during planning)

1. **App runtime:** "binary in S3" suggests a self-contained compiled binary
   (Go/Rust?) → `app-runtime` may be near-empty (just libc/CA certs). Confirm
   from the maps/dora repos.
2. **Build-IAM feasibility** (see above) — the gating risk.
3. **Versioning:** pinned `VERSION` (reproducible — recommended) via Terraform
   var / SSM parameter, vs `latest`.

## Success criteria

- `packer build` produces a tagged, self-owned `group5-procal-app-*` AMI.
- Terraform launches maps/dora from the baked AMI; the instance pulls its binary
  from S3 and runs it under systemd.
- PR pipeline gates `packer/` + `ansible/` (`fmt`/`validate`/`lint`).
- The stock-Ubuntu fallback keeps configs planning before the first bake.

## Decomposition

This spec is **#1 of 3**. Specs 2 (sonar/grafana/runner) and 3 (atlantis/openvpn)
reuse this foundation (`base`/`agents`, the build pipeline, the build-IAM
resolution) and are out of scope here.
