# Ansible / Packer deploy runbook

Operator guide for deploying the procal apps (`maps`, `dora`) with Ansible +
Packer. Read this before running a deploy. For the why behind the design, see
[`docs/superpowers/specs/2026-06-27-ansible-pipeline-redesign-design.md`](superpowers/specs/2026-06-27-ansible-pipeline-redesign-design.md)
and the plan
[`docs/superpowers/plans/2026-06-27-ansible-pipeline-redesign.md`](superpowers/plans/2026-06-27-ansible-pipeline-redesign.md).

> `boots` is **not** in this model — it's a Lambda (`modules/boots`), deployed by
> Terraform. This runbook is only about the `maps` / `dora` EC2 apps.

## Deploy model in one paragraph

The Ansible roles (`base`, `nginx`, `alloy`, `maps`, `dora`, `deploy`) are
connection-agnostic and consumed **two ways**:

- **Staging** runs a stock Ubuntu 22.04 AMI. The **full** playbook
  (`playbooks/site.yml`) is **pushed live** over the `community.aws.aws_ssm`
  connection — it provisions the box *and* deploys the app, including the
  staging-only nginx TLS reverse proxy.
- **Prod** ASG instances boot a **Packer-baked** `group5-procal-app` AMI (same
  provision roles via `playbooks/bake.yml`, **no nginx** — the ALB fronts prod).
  The app itself is **not** baked in; a fresh instance pulls it at boot, and
  fleet redeploys are pushed with `playbooks/deploy.yml` over `aws_ssm`.

## Where the pipelines run

| Pipeline | Runner | Image |
| --- | --- | --- |
| `staging-deploy` | **in-VPC self-hosted Docker runner (`procalvpc`)** | `python:3.12-slim` |
| `prod-bake` | in-VPC self-hosted Docker runner (`procalvpc`) | `python:3.12-slim` |
| `prod-deploy` | **in-VPC self-hosted Docker runner (`procalvpc`)** | `python:3.12-slim` |

All lanes run on the **in-VPC `procalvpc` self-hosted Docker runner**
(`runs-on: [self.hosted, linux, procalvpc]`) — migrated off Bitbucket cloud
minutes. Note the Ansible pushes don't *need* VPC reachability: the
`community.aws.aws_ssm` connection reaches instances through the **SSM API plus
the instance's own outbound SSM agent** — there is no inbound network path into
the VPC — so the runner being in-VPC is a cost decision, not a reachability
requirement. The `python:3.12-slim` step image ships no AWS CLI or
session-manager-plugin, so each step installs `ansible-core`, `boto3`,
`awscli`, and the SSM plugin before running.

## Auth

All the Ansible/Packer lanes (`staging-deploy`, `deploy-playbook`,
`shared-deploy`, `prod-bake`, `prod-deploy`) authenticate via **Bitbucket OIDC
→ `learner-atlantis-role`**
(`arn:aws:iam::092201262369:role/learner-atlantis-role`, region
`ap-southeast-3`). This is the mentor-owned role with Route 53 access and no
permissions boundary — do not edit it.

## The artifact + version contract

| Thing | Value |
| --- | --- |
| App artifact | `s3://group5-procal-artifacts/<app>/<sha>.tar.gz` |
| Version pointer | SSM Parameter `/group5-procal/<env>/<app>/current-sha` |
| `<app>` | `maps` or `dora` |
| `<env>` | `staging` or `prod` |
| App ports | maps `5173`, dora `8000` |

The **app repos** build and publish the `<app>/<sha>.tar.gz` tarball to the
artifacts bucket; this infra repo only consumes it. The flow:

1. A deploy runs `pull-and-restart.sh <app> <sha>` on the host, which downloads
   `s3://group5-procal-artifacts/<app>/<sha>.tar.gz`, unpacks it to
   `/opt/procal/<app>/releases/<sha>`, runs the optional
   `/opt/procal/hooks/<app>.sh` hook (e.g. dora's alembic migration), flips the
   `/opt/procal/<app>/current` symlink, then `systemctl restart <app>.service`.
2. A **fresh ASG instance reads the `current-sha` pointer at boot** via
   `procal-boot.service` (a oneshot unit baked into the AMI) and self-deploys
   the current release — so a new prod node comes up already running the latest
   shipped SHA without anyone pushing to it.

**Hosts never write the pointer** (ADR 0001 — instance IAM is read-only on it).
The pointer has exactly two writers: the **app CI** sets the *staging* pointer
when it publishes an artifact, and the **`prod-deploy` pipeline** sets the
*prod* pointer from its `DEPLOY_SHA` input. Promotion = flipping the prod
pointer; artifacts are env-agnostic and never copied per environment.

**Continuous staging deployment (since 2026-07-14):** the app repos no longer
use release tags as triggers. Every merge to an app repo's main mints the next
semver itself (patch bump by default; `[minor]`/`[major]` in the merge commit
message bump those), pushes the `vX.Y.Z` git tag as an atomic version claim,
publishes `<app>/X.Y.Z.tar.gz`, writes the staging pointer, and converges
staging — no human tagging. Tags are the version catalogue for promotion.
Prod is unchanged for maps/dora (this repo's `prod-deploy`, `DEPLOY_SHA` = any
version staging has proven); boots promotes via its own `prod-deploy` custom
pipeline (`VERSION` input) since its Lambda deploy lives in the app repo.

The same `group5-procal-artifacts` bucket also serves as the `aws_ssm`
connection's file-transfer bucket (`ansible_aws_ssm_bucket_name` in
`ansible/inventory/group_vars/all.yml`).

## Dynamic inventory convention

Inventory is `amazon.aws.aws_ec2` (`ansible/inventory/aws_ec2.yml`): it discovers
running instances tagged `Project=procal` **and named `group5-procal-*`** (other
groups tag `Project=procal` too — the name prefix keeps their boxes out of our
sweeps) and builds keyed groups from tags —
`env_<env>` (e.g. `env_staging`, `env_prod`) and `svc_<service>` (e.g.
`svc_maps`, `svc_dora`). The host's `instance_id` becomes
`ansible_aws_ssm_instance_id` for the SSM connection.

**Always scope a run with `--limit`:** `--limit env_staging` for a staging push,
`--limit env_prod` for a prod fleet deploy. The role gating in `site.yml`
(`maps`/`dora` only on hosts tagged with that service; `nginx` only when
`env == "staging"`) keys off the same instance tags.

## Staging nginx: self-signed cert + iOS ATS

Staging has **no ALB**, and the iOS app hits dora directly. **iOS App Transport
Security refuses plain HTTP**, so the `nginx` role terminates TLS on `:443` and
proxies to the local app port — but **Let's Encrypt cannot issue** for
`*.private.devopsinstitute.id` (DNS-01 validates over *public* DNS, and that's a
**private** Route 53 zone — NXDOMAIN to LE's resolvers). So staging nginx uses a
**self-signed cert**; the iOS app must **trust that cert / add an ATS
exception** for the staging host. Prod is unaffected — it uses the ALB's real
ACM cert, and the `nginx` role is skipped on prod (`when: env == "staging"`).

---

## Running each pipeline

These are all **custom** pipelines (Bitbucket UI → Pipelines → Run pipeline →
pick the branch). All of them run straight through once triggered —
`prod-deploy` has **no manual step inside it**: launching the custom pipeline
and typing `APP`/`DEPLOY_SHA` *is* the deliberate, audited human gate
(Bitbucket forbids a manual first step anyway).

### 1. `staging-deploy` — provision + deploy staging (Ansible push)

**When:** to provision a new/changed staging box, or to roll staging to a new
app SHA. Runs the **full** `site.yml` (base, nginx, alloy, the matching app
role, deploy) live against staging over `aws_ssm`.

**What it does:**

```
ansible-playbook -i inventory/aws_ec2.yml playbooks/site.yml --limit env_staging
```

**Operator steps:** ensure the app's `<sha>.tar.gz` is already in
`s3://group5-procal-artifacts/<app>/`, then run the `staging-deploy` custom
pipeline. To deploy a specific SHA, set the matching `current-sha` (or pass the
app's deploy var) before/as part of the run.

### 2. `prod-bake` — build the `group5-procal-app` AMI (Packer)

**When:** the **provision** layer changed (base/alloy/maps/dora roles, OS
packages, systemd units, the boot self-deploy unit) — i.e. anything that should
be baked into the prod ASG's golden image. **Not** needed for an app-only code
change (that's `prod-deploy`).

**What it does:** Packer launches a stock Ubuntu 22.04 instance, runs
`playbooks/bake.yml` (base + alloy + maps + dora, **no nginx, no deploy**), and
registers an AMI named `group5-procal-app-<git_sha>`:

```
cd packer && packer init app.pkr.hcl \
  && packer build -var "git_sha=${BITBUCKET_COMMIT:0:7}" app.pkr.hcl
```

**After baking:** point the prod ASG launch template at the new AMI via the
Terraform service-asg / prod env config, then `apply-prod`. New instances boot
the baked platform and self-deploy the current app SHA via `procal-boot.service`.

**Same-commit re-bake is a no-op refusal (expected):** the AMI name is keyed to
the commit (`group5-procal-app-<git_sha>`), so re-running `prod-bake` on a SHA
that already has an AMI fails fast with `AMI Name: ... is used by an existing
AMI` before launching anything. That's the idempotency guard working — prod is
already on the image this commit would produce. To get a fresh bake, land a new
commit on main (any change bumps the SHA). Don't reach for Packer's
`force_deregister`: it would deregister the AMI the live launch template points
at.

### 3. `prod-deploy` — promote + deploy one prod app (MANUAL, per-app)

**When:** to promote a validated version to prod **without** rebaking. One run
= one app = one version id. Promoting maps *and* dora = two runs.

**Inputs (Run Pipeline dialog):** `APP` (`maps` | `dora`) and `DEPLOY_SHA` (the
artifact version id — the value staging currently runs is the usual source:
`aws ssm get-parameter --name /group5-procal/staging/<app>/current-sha`).

**What it does, in order:**

1. Validates `s3://group5-procal-artifacts/<APP>/<DEPLOY_SHA>.tar.gz` exists —
   a typo'd id fails here, before anything is touched.
2. Writes the prod pointer:
   `/group5-procal/prod/<APP>/current-sha = <DEPLOY_SHA>`. The decision is now
   recorded — even if the push below dies, future ASG boots converge to it.
3. Pushes the `deploy` role to **that app's fleet only**:

```
ansible-playbook -i inventory/aws_ec2.yml playbooks/deploy.yml --limit "svc_<APP>:&env_prod"
```

Each host pulls the artifact, runs hooks, flips the symlink, restarts the
service. Hosts already on `<DEPLOY_SHA>` and healthy no-op (idempotent).

**Operator steps:** run the `prod-deploy` custom pipeline, fill in `APP` +
`DEPLOY_SHA`, and launch it. That launch is the audited promotion — there is no
further manual step inside the pipeline.

## Typical scenarios

| You want to… | Pipeline(s) |
| --- | --- |
| Ship an app code change to staging | `staging-deploy` |
| Ship an app code change to prod (fleet already on the baked AMI) | `prod-deploy` (manual) |
| Change OS packages / provision roles for prod | `prod-bake`, then repoint the ASG AMI + `apply-prod` |
| Stand up / re-provision a staging box from scratch | `staging-deploy` (runs the full `site.yml`) |

## Quick reference

- Playbooks: `ansible/playbooks/site.yml` (staging full), `bake.yml` (Packer
  provision), `deploy.yml` (deploy-only push).
- Connection + transfer bucket: `ansible/inventory/group_vars/all.yml`.
- Inventory: `ansible/inventory/aws_ec2.yml` (groups `env_*`, `svc_*`).
- Deploy mechanics: `ansible/roles/deploy/` (`pull-and-restart.sh`,
  `procal-boot.service.j2`).
- Packer source: `packer/app.pkr.hcl`.
- Pipelines: `bitbucket-pipelines.yml` (`custom:` → `staging-deploy`,
  `prod-bake`, `prod-deploy`).
