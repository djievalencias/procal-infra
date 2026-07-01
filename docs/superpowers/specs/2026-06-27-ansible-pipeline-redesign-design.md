# Spec — Ansible roles consumed two ways: staging push · prod Packer bake

- **Date:** 2026-06-27
- **Status:** Draft — design approved in brainstorming; pending review.
- **Owner:** Dedrick (network/shared/CI)
- **Supersedes** the all-Packer app-AMI design (`2026-06-27-packer-ansible-app-ami-design.md`) for the *deploy/provision* model. The earlier doc's "bake-only / single-binary / immutable-refresh" wording no longer applies.

## Goal

One set of Ansible roles, **consumed two ways depending on environment**:
- **staging** (single EC2, no ALB) → **traditional Ansible push**: a custom pipeline runs the playbook over `aws_ssm` against the live instances (dynamic inventory). Stock AMI, configured live.
- **prod** (ASGs) → **Packer bake**: the same provision roles bake an immutable AMI so autoscaling/replacement is self-sufficient.

This gives hands-on push iteration on staging and autoscaling-safe immutability on prod, with the roles written once. boots is a Lambda — out of scope entirely.

## Why the split (the autoscaling constraint)

Pipeline-push config management can't configure an instance the ASG launches on its own (no human/pipeline trigger fires on "instance born"). So **prod ASGs must boot a ready image → Packer**. Staging instances aren't an ASG (a replacement is a Terraform action), so **push is fine there** and avoids baking.

## Decisions

1. **Shared roles:** `base`, `nginx`, `alloy`, `maps`, `dora`, `deploy` — connection-agnostic (run under `aws_ssm` from the pipeline, `local` in the Packer build, `local` at prod boot).
2. **Staging = push, stock AMI, no Packer.** Custom pipeline → `ansible-playbook -i aws_ec2.yml -c aws_ssm` limited to `env=staging`.
3. **Prod = Packer bake** of the platform (runtime + deploy mechanism) from the provision roles; the ALB fronts prod (no nginx there); app pulled at boot + pushed via `aws_ssm`.
4. **Connection = `community.aws.aws_ssm`** — no SSH, no open :22, no keys. Because `aws_ssm` reaches instances via the SSM API + the instance's outbound agent (no inbound VPC path needed), the push/deploy pipelines run on the **default Bitbucket cloud runner** (not the in-VPC `procalvpc` runner), OIDC → `learner-atlantis-role`.
5. **nginx role = staging-only, self-signed TLS.** Staging has no ALB and the future iOS app hits dora directly; **iOS App Transport Security requires HTTPS**, so nginx terminates TLS on :443 → local app port. **Let's Encrypt does NOT work** for `*.private.devopsinstitute.id` — DNS-01 validates over *public* DNS and that's a private Route53 zone (NXDOMAIN for LE's resolvers). So the cert is **self-signed**; the iOS app trusts it / adds an ATS exception for the staging host. Prod uses the ALB's real ACM cert (unchanged).
6. **provision + deploy** both done by Ansible (not just provisioning).
7. boots = Lambda (`update-function-code`), no AMI/instance/Ansible.

## The apps (from `~/Dev/maps-learner-5`, `~/Dev/dora-learner-5`)

- **maps** = Next.js 15 standalone, `node server.js` :5173. Artifact `maps-<sha>.tar.gz` (`.next/standalone` + static + public).
- **dora** = FastAPI, `uvicorn app.main:app` :8000, health `/health`, **`alembic upgrade head` before restart**. Artifact `dora-<sha>.tar.gz` (`app alembic alembic.ini vendor`). Reads DB creds from `RDS_SECRET_ARN`; env keys from its `.env.example`.
- Both publish `s3://group5-procal-artifacts/<app>/<sha>.tar.gz` from their own repos.

## Roles

| Role | Does | staging | prod (bake) |
|---|---|---|---|
| `base` | OS, common pkgs, **SSM agent**, hardening | ✓ | ✓ |
| `nginx` | reverse proxy :443 (self-signed) → local app port | ✓ | ✕ (ALB fronts prod) |
| `alloy` | Grafana Alloy → Loki/Mimir | ✓ | ✓ |
| `maps` | Node 20 + `maps.service` | ✓ (maps host) | ✓ |
| `dora` | Python 3.12 + `dora.service` | ✓ (dora host) | ✓ |
| `deploy` | pull `<app>/<sha>.tar.gz`, dora `alembic upgrade head`, restart, write SSM `current-sha` | ✓ | ✓ (boot + push) |

`nginx` is gated `when: env == "staging"`. maps/dora roles select by the host's `service` tag.

## Inventory, connection, auth

- `amazon.aws.aws_ec2` dynamic inventory; `keyed_groups` on `tag:service` + `tag:env`; `filters` to the run's env. Hosts addressed by instance id over SSM.
- Connection `community.aws.aws_ssm` (S3 bucket for the SSM file transfer = the artifacts bucket or a dedicated transfer prefix).
- Runs on the **default Bitbucket cloud runner** (the `aws_ssm` connection needs no VPC reachability — it goes through the SSM API + the instance agent); OIDC → `learner-atlantis-role`; needs `ssm:StartSession`/`SendCommand`, `ec2:DescribeInstances`, `s3` for transfer.

## Data flow

- **Staging deploy:** `staging-deploy` custom pipeline → `ansible-playbook` (full roles) via `aws_ssm`, `env=staging` → provision (idempotent) + deploy in place.
- **Prod bake:** `prod-bake` custom pipeline → Packer + provision roles → tagged `group5-procal-app` AMI → Terraform points the prod launch template at it.
- **Prod app deploy:** `prod-deploy` custom pipeline → `deploy` role via `aws_ssm` to live prod instances **+** bump SSM `current-sha`; new/replaced ASG instances boot the baked AMI and run `deploy` `local` (cloud-init) reading `current-sha`.

## Testing

`ansible-lint` + `--syntax-check` per role; `ansible-playbook --check` (dry-run) against staging as a PR gate; `packer validate` for the prod bake; `shellcheck` on scripts.

## Open questions

1. Self-signed cert lifecycle on staging (regen on hostname change; how the iOS app trusts it — ATS exception vs device profile). 
2. Whether maps/dora expose `/metrics` for Alloy to scrape, or logs-only for now.
3. The `aws_ssm` connection's S3 transfer bucket/prefix + the matching IAM.

## Out of scope

boots (Lambda); the maps/dora app code (their repos); prod ALB/ACM (already built in `envs/prod/edge.tf`).
