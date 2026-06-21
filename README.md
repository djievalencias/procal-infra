# procal-infra (v2 — Terraform only)

IaC for **group5-procal** on the AWS Learners account (`092201262369`, `ap-southeast-3`).
Terraform only — **no Ansible, no Packer**. Instances boot from a **stock Ubuntu 22.04
LTS AMI** + cloud-init `user_data` (no baked AMIs). The full prior design is
preserved on branch **`archive/pre-rewrite`** (good to copy patterns from).

## Layout
```
terraform/
  bootstrap/        # one-time (human): state bucket + CI OIDC + artifacts   [P1 ✅]
  modules/
    network/        # subnets, route tables, security groups (staging+prod)  [P1 ✅]
    ci-oidc/        # artifacts bucket + per-app deploy roles (called by bootstrap) [P1 ✅]
    instance-iam/   # per-service EC2 role + instance profile (+ boundary)    [P2 ✅]
    instance/       # single EC2 instance (Ubuntu 22.04) — used by staging    [P2 ✅]
    service-asg/    # launch template (Ubuntu 22.04) + ASG + target group     [P2 ✅]
    boots/          # boots Lambda (placeholder zip) + exec role + SQS event-source [P1 ✅]
    data/           # RDS (RDS-managed master password)                       [P3 ✅]
    sns-sqs/        # event backbone: SNS topic + SQS + DLQ                    [P3 ✅]
    secrets/        # per-service app-cred Secrets Manager containers          [P3 ✅]
  shared/           # network + zones/ACM data sources + ssm/per-svc IAM + OUTPUTS [P1 ✅]
  envs/staging/     # compute.tf [P2 ✅] · data/events/secrets/iam.tf [P3 ✅] · edge.tf [P3 TODO]
  envs/prod/        # compute.tf [P2 ✅] · data/events/secrets/iam/edge.tf [P3 ✅]
```
> The procal **VPC is self-owned** (`10.20.0.0/16`): the `network` module creates
> the VPC + IGW + a single NAT gateway + subnets/route tables + security groups,
> plus a `mgmt-public` subnet that hosts the NAT and a dedicated **OpenVPN** box
> (in `shared/vpn.tf`) — the OpenVPN client CIDR (`10.8.0.0/24`) is the new
> `staging_vpn_cidr`. The Route 53 zones and the ACM cert are still **referenced
> (data sources), never created.**

> **Status (2026-06-21):** `bootstrap` is applied. `shared` was **destroyed and
> is being re-pivoted to the self-owned VPC** — the rewritten `network` module +
> `vpn.tf` are written and `validate`/`test`-green, but **not yet re-applied**.
> Outstanding: re-apply `shared` then the env stacks, install OpenVPN over SSM +
> add the client-CIDR→ENI routes, the `user_data` self-deploy (P2),
> `envs/staging/edge.tf` (P3), and boots wiring.

---

# Who builds what

Everyone builds against the **shared outputs** (the contract) in
`terraform/shared/outputs.tf`, read via `terraform_remote_state`. Each env
root is split into `compute.tf` / `data.tf` / `events.tf` / `secrets.tf` /
`iam.tf` / `edge.tf` so P2 and P3 don't collide in one file.

## ✅ P1 — Foundation & Network (DONE)
On `main`: the state bucket, the `network` module (self-owned VPC + IGW + single
NAT + subnets / route tables / security groups for staging + prod, plus the
mgmt-public subnet + OpenVPN SG), and `shared/` which adds the OpenVPN EC2
(`vpn.tf`) and exports the contract below (incl. the per-service IAM policy
ARNs from `shared/iam.tf`). `bootstrap` also creates the **CI/CD identity** (the
`group5-procal-artifacts` bucket + the per-app Bitbucket OIDC **deploy** roles
`group5-procal-deploy-{maps,dora,boots}-role`, via `modules/ci-oidc`) — it lives in
bootstrap because CI must never manage the identity it assumes.

> **Infra CI does NOT use a `group5-procal-infra-{plan,apply}` role** — those were
> retired. `LearnerRoleBoundary-Ch1` (the mandatory learner boundary) doesn't permit
> route53, so a boundaried role can't run `shared`/`edge` (they data-source/create
> Route 53 records). Instead the **infra pipeline assumes the mentor's
> `learner-atlantis-role`** (no permissions boundary → can do route53/DNS) via
> Bitbucket OIDC. The root `bitbucket-pipelines.yml` has a manual
> `custom: infra-oidc-smoke` pipeline that proves this — it assumes
> `learner-atlantis-role` and runs `terraform init`+`plan` on `shared`.
> (Running `shared` locally as the SSO learner identity also works — it has
> route53/ACM read and can create the network/IAM; the boundary only ever bound
> the retired CI roles.)

The `envs/staging` + `envs/prod` **roots read the shared outputs** via
`terraform_remote_state` (as `local.s`) with their own `providers.tf` / `backend.tf`,
so P2/P3 just add `compute.tf` / `data.tf` / `edge.tf` next to the existing `main.tf`.

**Outputs P1 gives you** (`data.terraform_remote_state.shared.outputs.<name>`):

| Output | What it is |
|--------|------------|
| `vpc_id`, `vpc_cidr` | the self-owned procal VPC (`10.20.0.0/16`) |
| `staging_private_subnet_ids` | staging subnets (2) |
| `prod_public_subnet_ids`, `prod_private_subnet_ids` | prod subnets (2 each) |
| `sg_staging_{maps,dora,rds}_id` | staging security groups |
| `sg_prod_{pubalb,internal_alb,maps,dora,rds}_id` | prod security groups |
| `public_zone_id`, `procal_zone_id`, `private_zone_id` | Route 53 zone ids |
| `maps_certificate_arn` | the ISSUED ACM cert (covers `group5-procal.*` **and** `-api.*`) |
| `ssm_access_policy_arn` | customer-managed SSM policy to attach to instance roles |
| `s3_read_policy_arns` | map `{maps,dora,boots}` → per-service artifact-bucket read policy ARN |

## ✅ P2 — Compute & Delivery (modules + wiring DONE; self-deploy still open)
The app compute tier and how code gets onto it (no Ansible/Packer → `user_data`).
*(CI/CD auth — the OIDC + deploy roles + artifacts bucket — is done in P1's `bootstrap`; each app pipeline assumes its `group5-procal-deploy-{app}-role` and pushes artifacts to `s3://group5-procal-artifacts/<svc>/...`.)*

**Files & AWS resources (built):**

| File | Creates |
|------|---------|
| `modules/instance-iam/` | per-service EC2 **IAM role** + **instance profile** (with the `LearnerRoleBoundary-Ch1` boundary) that attaches customer-managed policy ARNs |
| `modules/instance/` | a single **`aws_instance`** (Ubuntu 22.04, IMDSv2-required, encrypted gp3 root) — used by **staging** |
| `modules/service-asg/` | **launch template** (Ubuntu 22.04 + optional `user_data`) + **ASG** (registered to its target group) + **target group** + scaling policy — used by **prod** |
| `envs/staging/compute.tf` | 2 × `module.instance` (maps `t3.small`, dora `t3.micro`) in the staging private subnet, no public IP |
| `envs/prod/compute.tf` | maps + dora **ASGs** via `module.service-asg` (`t3.micro`, app_port 5173 / 8000) |

**AMI:** both compute modules data-source the latest **Ubuntu 22.04 LTS** image from
Canonical (owner `099720109477`) via `data.aws_ami.ubuntu` — *not* a baked AMI.
> ⚠️ **Divergence from the original plan:** the spec called for stock **Amazon Linux
> 2023** (via the AL2023 SSM parameter); the modules as built use **Ubuntu 22.04**.
> Reconcile intent — either update this README's premise or switch the modules back.

**You read:** `sg_*_id`, `*_subnet_ids`, `s3_read_policy_arns`, `ssm_access_policy_arn` (attach to instance roles via `instance-iam`).
**You hand P3:** each `service-asg` exposes `asg_name` + `target_group_arn` → P3 registers those on the ALBs.

**Still OPEN (the remaining P2 work):**
- **`user_data` self-deploy is NOT wired.** Both compute modules accept an *optional*
  `user_data` input (default `null`), but the env `compute.tf` passes none — so
  instances/ASGs boot **bare** (no app). There is no `user-data/` dir yet. The TODO:
  render a cloud-init script that installs the runtime, pulls the artifact from
  `s3://group5-procal-artifacts/<svc>/<sha>`, writes + starts a systemd unit, and
  pass it as `user_data`.
- **Tests:** `instance-iam` / `instance` / `service-asg` have no `tests/` suite yet.

**Done when:** a box boots and **self-deploys** the app; prod ASGs launch healthy targets.
**Rules:** every role gets `LearnerRoleBoundary-Ch1`; **customer-managed policies only**; instances **≤ t3.medium**; keypair **`Group2-aform-dedrick-keypair`**.

## 🔨 P3 — Data, Edge & Events (data/events/secrets DONE; edge partial)
The database, the front door (ALBs + DNS), and the event backbone.

**Files & AWS resources:**

| File | Creates | Status |
|------|---------|--------|
| `modules/data/` | **RDS Postgres** with `manage_master_user_password = true` (AWS owns + rotates the master secret — **no password in state**) + db subnet group + parameter group (`-pg`). Outputs `db_endpoint`, `master_user_secret_arn`. | ✅ |
| `modules/sns-sqs/` | **SNS topic** + the boots-notifications **SQS queue** + **DLQ** + redrive (generic, `for_each`-driven) | ✅ |
| `modules/secrets/` | per-service **Secrets Manager** containers (generic, `for_each`-driven) | ✅ |
| `modules/boots/` | the **boots Lambda** (placeholder zip + `lifecycle.ignore_changes` so **boots-learner-5** owns the code via `update-function-code`) + exec role + SQS **event-source-mapping** | ✅ built |
| `envs/{staging,prod}/data.tf` | staging RDS (Single-AZ) / prod RDS (deletion-protected, 14-day backups) | ✅ |
| `envs/{staging,prod}/events.tf` | the SNS/SQS/DLQ event backbone via `module.sns-sqs` | ✅ |
| `envs/{staging,prod}/secrets.tf` | the per-service secret containers via `module.secrets` | ✅ |
| `envs/prod/edge.tf` | **public ALB** (HTTPS via `maps_certificate_arn`; default→maps, host-rule `group5-procal-api.*`→dora) + **internal ALB** + target groups + listeners + **Route 53 records** | ✅ |
| `envs/staging/edge.tf` | **private-zone A records** → each box's private IP (no ALB in staging) | ⛔ TODO (not created) |

**You read:** `*_subnet_ids`, `sg_*_rds_id`, `sg_prod_pubalb_id`, `sg_prod_internal_alb_id`, `public_zone_id`, `private_zone_id`, `maps_certificate_arn`; **plus P2's** `asg_name` + `target_group_arn`.

**Still OPEN:**
- **`envs/staging/edge.tf`** — staging has no edge file yet (private A records to the box IPs).
- **boots wiring** — the `module "boots"` block in `envs/{staging,prod}/compute.tf` is
  **commented**. It expects `local.s.boots_queue_arn` (from `sns-sqs`) and
  `local.s.boots_smtp_secret_arn` (an SMTP secret) exported as **shared outputs**.
  Add the SMTP secret to the secrets map + export both, then uncomment.
- **Tests:** `data` / `sns-sqs` / `secrets` have no `tests/` suite yet.

**ACM / Route 53 — important:**
- **Do NOT create an ACM cert.** Reuse `maps_certificate_arn` on the public ALB's HTTPS listener. The internal ALB is HTTP-only → no cert.
- **Do NOT create Route 53 zones.** They're referenced by P1. You only create **records** (A / alias) inside them, using `public_zone_id` / `private_zone_id`.
- **Internal-ALB private zone:** implemented in `envs/prod/edge.tf` — confirm it points at the intended group5 zone (`group5-procal-intalb.devopsinstitute.id` vs the mentor-owned `dora.procal.devopsinstitute.id`).

---

## How to wire an env root (P2/P3)
Every `envs/*/main.tf` (P1 sets these up) reads shared state:
```hcl
data "terraform_remote_state" "shared" {
  backend = "s3"
  config  = { bucket = "group5-procal-tfbucket", key = "procal/shared/terraform.tfstate", region = "ap-southeast-3" }
}
locals { s = data.terraform_remote_state.shared.outputs }
# then in compute.tf / data.tf / edge.tf: local.s.sg_prod_maps_id, local.s.public_zone_id, ...
```

## Conventions
- Names: `group5-procal-<env>-<role>-<type>` (`-sg` / `-rt` / `-role`); `env` ∈ `staging | prod | shared`.
- Every IAM role carries `LearnerRoleBoundary-Ch1`; **only customer-managed policies** (AWS-managed attaches are denied).
- Instances ≤ **t3.medium** (account cap); keypair **`Group2-aform-dedrick-keypair`**.
- Commit `*.tfvars.example` only — real `*.tfvars` are gitignored. Don't commit secrets.

## Tests
P1 configs ship native `terraform test` unit suites under their `tests/` dir.
They run **against a fully mocked AWS provider** (mostly `plan`; a couple of
network assertions use a mocked `apply` for computed ids) — no credentials, no
real resources, no network — so anyone (and CI) can run them:
```
cd terraform/modules/network && terraform init -backend=false && terraform test
cd terraform/modules/ci-oidc  && terraform init -backend=false && terraform test
cd terraform/bootstrap        && terraform init -backend=false && terraform test
cd terraform/shared           && terraform init -backend=false && terraform test
cd terraform/modules/boots    && terraform init -backend=false && terraform test
```
They assert the things that must not silently drift: subnet count/CIDRs, NAT
routing, that only the public ALB is internet-facing (and only on 80/443),
that RDS only takes 5432 from dora, that staging + all SSH stay VPN-locked,
the state bucket's versioning/SSE/public-access hardening, the OIDC role names +
mandatory boundary, and the shape of the outputs contract.
> **TODO:** the P2/P3 modules — `instance-iam`, `instance`, `service-asg`, `data`,
> `sns-sqs`, `secrets` — still need their own `tests/` suites (same pattern).

## Apply order
```
cd terraform/bootstrap && terraform init && terraform apply   # state bucket + CI OIDC + artifacts (run ONCE, by a human/SSO admin)  [applied ✅]
cd ../shared          && terraform init && terraform apply    # network + zones/ACM + IAM policies + outputs                          [applied ✅]
cd ../envs/staging    && terraform init && terraform apply
cd ../envs/prod       && terraform init && terraform apply
```
`bootstrap` is the only human-run step: it creates the artifacts bucket + per-app
deploy roles, so everything after it can run in CI. Infra CI assumes the mentor's
**`learner-atlantis-role`** (no permissions boundary → can do route53/DNS) — NOT a
boundaried `infra-apply` role, since `LearnerRoleBoundary-Ch1` denies route53 and
`shared`/`edge` need it. The deploy roles live in bootstrap on purpose — CI must not
be able to manage the identity it assumes. `bootstrap` keeps LOCAL state; migrate it
into the bucket after first apply.
> **Gotcha (first `shared` apply):** the 2026-06-18 ClickOps teardown left **orphan
> subnets + route tables** behind; a clean apply hits `InvalidSubnet.Conflict`.
> Delete the leftover empty subnets + their route tables first (verify 0 ENIs), then apply.
