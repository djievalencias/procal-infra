# CLAUDE.md — procal-infra (v2)

Guidance for Claude Code (and humans) working in this repo. Read this before
making changes. The full build spec lives in [README.md](README.md); this file
captures the invariants and conventions that must not be broken.

## What this is

`procal-infra` v2 is a **from-scratch, Terraform-first** rewrite of the group5
"procal" infrastructure (the `maps`, `dora`, and `boots` apps). Terraform owns
the VPC/instances/ASGs/data/edge; the `maps`/`dora` **app layer is provisioned
and deployed by Ansible** (with Packer for the prod golden AMI) — see the **App
deploy model** below. `boots` stays a Lambda (`modules/boots`).
App/staging/prod/Atlantis instances **and the OpenVPN box** run **Ubuntu 22.04
(Jammy)** (`modules/instance`, `modules/service-asg`, `shared/vpn.tf`, and the
Packer source → use `apt-get`). The pre-rewrite IaC is preserved on branch
`archive/pre-rewrite`.

> The original v2 pivot read "No Ansible, no Packer, no baked AMIs — instances
> boot a stock AMI + cloud-init `user_data`." That has been **superseded** for
> the app layer (see the next subsection); the OpenVPN box is a
> `modules/instance` EC2 (adopted 2026-07-15 — AMI-pinned, IMDSv2) provisioned
> by the ansible `openvpn` role via `shared-deploy`, not by user_data.

### App deploy model (maps / dora)

The Ansible roles (`base`/`nginx`/`alloy`/`maps`/`dora`/`deploy`, under
`ansible/`) are consumed **two ways**:

- **Staging** runs a **stock** Ubuntu AMI; the full `playbooks/site.yml` is
  **pushed live via `community.aws.aws_ssm`** (no VPC reachability needed — the
  push runs on the in-VPC self-hosted Docker runner) — it provisions *and* deploys.
  Staging nginx terminates TLS with a **self-signed cert** (Let's Encrypt can't
  validate the private Route 53 zone; the iOS app trusts it / adds an ATS
  exception). Prod has an ALB, so no nginx.
- **Prod** ASG instances boot a **Packer-baked `group5-procal-app` AMI** (same
  provision roles via `playbooks/bake.yml`). The app is **not** baked in: it
  ships as an **S3 tarball** (`s3://group5-procal-artifacts/<app>/<sha>.tar.gz`)
  that a fresh instance **pulls at boot** (`procal-boot.service`, keyed off the
  SSM `/group5-procal/<env>/<app>/current-sha` pointer); fleet redeploys are
  pushed deploy-only via `aws_ssm`.

Full operator details (the `staging-deploy` / `prod-bake` / `prod-deploy`
pipelines, the artifact/version contract, the inventory `--limit env_*`
convention) live in **[`docs/ansible-pipeline-runbook.md`](docs/ansible-pipeline-runbook.md)**;
the design rationale is in `docs/superpowers/specs/` + `docs/superpowers/plans/`
(the `2026-06-27-ansible-pipeline-redesign*` files). Auth for all of them is
OIDC → `learner-atlantis-role`.

- **AWS account:** `092201262369` · **region:** `ap-southeast-3`
- **Local apply identity:** the SSO profile `092201262369_AWS-Learners-Permission`
  (`export AWS_PROFILE=092201262369_AWS-Learners-Permission` first; `providers.tf`
  pins the region, **not** the profile). This identity can manage VPC/IAM and read
  Route 53 + ACM locally. If a command says "no valid credential sources," run
  `aws sso login --profile 092201262369_AWS-Learners-Permission`.
- **Team:** Dedrick (network/shared/CI), Sherly (instance-iam + per-service IAM),
  Valencia (RDS / sns-sqs / secrets). Committed env config (`*.auto.tfvars`) tags
  resources `owner = "group5"` (team tag — don't flip it to your name, or it
  ping-pongs every apply). For local `shared`/`bootstrap` runs, set `owner` to your name.

## Repo layout

```
terraform/
  bootstrap/         # S3 state bucket + ci-oidc (Bitbucket OIDC deploy roles, artifacts bucket). LOCAL state.
  modules/
    network/         # self-owned VPC + IGW + single NAT + subnets/RTs + SGs + OpenVPN SG
    instance-iam/    # per-service EC2 role + instance profile (boundary + customer policies)
    instance/        # single EC2 instance (staging, shared boxes, openvpn)
    service-asg/     # launch template + ASG + target groups (prod)
    data/            # RDS (manage_master_user_password=true)
    sns-sqs/         # SNS topic + SQS + DLQ
    secrets/         # Secrets Manager containers
    ci-oidc/         # Bitbucket OIDC deploy roles + artifacts bucket
    boots/           # boots Lambda (placeholder zip; app repo owns the code)
  shared/            # calls module.network; zones/ACM data sources; ssm + per-svc IAM; vpn.tf (OpenVPN EC2); OUTPUTS = the contract
  envs/staging/      # compute/data/events/secrets/iam(.tf); reads shared via terraform_remote_state
  envs/prod/         # compute/data/events/secrets/iam/edge(.tf)
ansible/             # app-layer roles + playbooks, consumed two ways (see App deploy model above)
packer/              # app.pkr.hcl — bakes the prod golden group5-procal-app AMI via bake.yml
alert-agent/         # Python service: firing Grafana alert -> AI "likely cause" Discord follow-up (see docs/alert-agent-runbook.md)
docs/                # ansible-pipeline-runbook.md (operations) + adr/ (decisions) + design notes
.claude/             # shared project skills + hooks (e.g. docs-sync)
```

## The contract

Env roots **never** reference each other or hardcode ids — they read everything
from `terraform/shared/outputs.tf` via `data.terraform_remote_state.shared`
(aliased `local.s`). **When you change `shared/outputs.tf`, you change the
contract** — keep existing output names/shapes stable so P2/P3 don't break. Add
new outputs; don't rename or remove.

## Apply order

`bootstrap` (once) → `shared` → `envs/staging` & `envs/prod`. Each is a separate
state (`procal/<dir>/terraform.tfstate` in `group5-procal-tfbucket`, S3-native
locking, no DynamoDB).

## Network / VPN (v2 pivot)

- The VPC is **self-owned**: `module.network` creates `aws_vpc` (`10.20.0.0/16`)
  + IGW + a **single NAT** (one EIP) + 7 subnets + 3 route tables + SGs. A
  dedicated `mgmt-public` subnet (`10.20.0.0/24`) hosts the NAT and the OpenVPN box.
- Private subnets reach the internet via the NAT. Internet-facing SGs: the public
  ALB SG (80/443) and the **Atlantis EC2 SG** (443, locked to Bitbucket webhook
  CIDRs — Atlantis is a public box that terminates its own TLS, no ALB). Staging
  app access is locked to `staging_vpn_cidr`; there is **no SSH ingress
  anywhere** — admin is SSM-only.
- **OpenVPN** (`shared/vpn.tf`): a dedicated EC2 (Ubuntu Jammy, `source_dest_check=off`,
  EIP, **SSM-only** admin) is how you reach private subnets. `staging_vpn_cidr`
  (`10.8.0.0/24`) is the **OpenVPN client CIDR**, not a single host. The OpenVPN
  install (`ansible/roles/openvpn` + `playbooks/openvpn.yml`) is **wired into the
  `shared-deploy` pipeline** (idempotent: `creates:`-guarded, so re-runs never
  rotate PKI) — run `shared-deploy` after any apply that (re)creates the box, or
  it comes back as bare Ubuntu. Client `.ovpn` profiles land in `/root/` on the
  box (fetch over SSM; a fresh box = fresh CA = re-issue profiles). The client-CIDR→ENI
  routes on the private route tables are **Terraform-managed**
  (`aws_route.vpn_clients_{staging,prod}` in `shared/vpn.tf`), so they follow the
  box's ENI across replacements. The instance **pins its AMI**
  (`ignore_changes = [ami]`): a new Canonical release must never replace this box
  as a side effect — replacement is a deliberate taint + apply + reprovision +
  re-issue-profiles operation.
- Route 53: the public `devopsinstitute.id` zone is **referenced (data source),
  never created.** Two zones are **ours, managed by `shared/main.tf`**:
  `procal.devopsinstitute.id` (recreated after an out-of-band deletion 2026-07)
  and `private.devopsinstitute.id` — a **split-horizon private zone** that
  deliberately shares its name with the mentor's. The mentor's copy is
  associated only with the old 172.31 VPC and `AssociateVPCWithHostedZone` on
  it is denied to every identity we hold (local SSO and atlantis role both,
  proven 2026-07-06), so our VPC resolves `*.private` via our own zone. Records
  for our services must live in OUR zone; our VPC cannot see other groups'
  `*.private` names (unused by us).
- The prod ALB **ACM certs ARE created** (with DNS validation) by `modules/acm-cert`
  in `envs/prod/edge.tf` — the maps cert (`group5-procal.*` + `-api` SAN) and the
  intalb cert. This replaced the old "reference the existing cert" data source that
  `shared/` used to expose as `maps_certificate_arn` (now removed).

## Hard rules (do not break)

- **New IAM roles MUST carry the `LearnerRoleBoundary-Ch1` permissions boundary**
  and attach **customer-managed** policies only — **attaching AWS-managed policies
  is denied** in this account. Use `modules/instance-iam` (it does this for you).
- **Never touch the mentor-owned `learner-atlantis-role`** — it's how the infra
  pipeline gets Route 53 (no boundary). We can't edit it (`UpdateAssumeRolePolicy`
  denied); the mentor owns it.
- **boots = `academytools/boots-learner-5` only.** `academytools/boots` is abandoned.
- Reuse the existing Bitbucket OIDC provider by ARN — creating/getting it is denied.

## Conventions

- **Names:** `group5-procal-<env>-<role>-<type>` (e.g. `-sg`, `-rt`, `-role`).
- **Commits:** Conventional Commits — `feat:`/`fix:`/`docs:`/`refactor:`/`test:`/
  `pipeline:`/`chore:`/`revert:`. **Pull before you push.** **Do NOT add a
  `Co-Authored-By` trailer** (no AI co-author line on any commit).
- **Always run `terraform fmt -recursive` before committing.**
- `.gitignore` keeps `.terraform.lock.hcl` tracked; ignores `.terraform/` and
  `*.tfvars` except `*.tfvars.example`. Never commit a real `terraform.tfvars`.

## Tests

Each config has a native `terraform test` suite under `tests/`, run against a
**fully mocked AWS provider** (no creds, no real resources):

```
cd terraform/modules/network && terraform init -backend=false && terraform test
cd terraform/shared          && terraform init -backend=false && terraform test
# also: modules/ci-oidc, modules/boots, bootstrap
```

Gotchas when adding tests:
- IAM data sources (`aws_iam_policy_document`, `aws_iam_policy`) need valid
  `mock_data` defaults (valid JSON / a real-looking ARN) or the provider's
  validators reject the mock strings.
- Asserting on a **computed** id (a NAT/IGW/subnet id) requires `command = apply`
  in the run block — under `command = plan` the value is unknown.
- SG `description` charset is limited — `>` is **not** allowed (use words like "to").

## Working norms for Claude

- This is real shared infra. **Don't `terraform apply`/`destroy` without explicit
  confirmation** — show the plan first. `validate`/`test`/`plan` are safe.
- Prefer `terraform -chdir=<dir> <cmd>` over `cd`.
- Keep modules generic + map-driven (`for_each`); per-env decisions live in `shared/`
  and the env roots, passed in as variables.
- Before pushing changes that touch `terraform/`, `ansible/`, `packer/`, or
  `bitbucket-pipelines.yml`, run the repo's **docs-sync** skill
  (`.claude/skills/docs-sync`) to verify the mapped doc sections — a committed
  hook (`.claude/hooks/docs-sync-nudge.sh`) also nudges on such commits.
