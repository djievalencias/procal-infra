# procal-infra (v2 — Terraform only)

IaC for **group5-procal** on the AWS Learners account (`092201262369`, `ap-southeast-3`).
Terraform only — **no Ansible, no Packer**. Instances boot from a stock Amazon
Linux 2023 AMI + cloud-init `user_data` (no baked AMIs). The full prior design is
preserved on branch **`archive/pre-rewrite`** (good to copy patterns from).

## Layout
```
terraform/
  bootstrap/        # one-time (human): state bucket + CI OIDC + artifacts   [P1 ✅]
  modules/
    network/        # subnets, route tables, security groups (staging+prod) [P1 ✅]
    ci-oidc/        # artifacts bucket + per-app deploy roles (called by bootstrap) [P1 ✅]
    instance-iam/   # per-service EC2 role + instance profile               [P2]
    service-asg/    # prod launch template (+user_data) + ASG + target group[P2]
    boots/          # boots Lambda (placeholder zip) + exec role + SQS event-source[P1 ✅]
    data/           # RDS (RDS-managed master password)              [P3 ✅]
    sns-sqs/        # event backbone: SNS topic + SQS + DLQ                  [P3 ✅]
    secrets/        # per-service app-cred Secrets Manager containers   [P3 ✅]
  user-data/        # cloud-init templates (maps.sh.tftpl, dora.sh.tftpl)   [P2]
  shared/           # network + zones/ACM data sources + ssm policy + OUTPUTS[P1 ✅]
  envs/staging/     # compute.tf [P2] · data.tf [P3 ✅] · edge.tf [P3] · main.tf [P1]
  envs/prod/        # compute.tf [P2] · data.tf [P3 ✅] · edge.tf [P3] · main.tf [P1]
```
> Shared VPC (`vpc-0a88d76ecbe3bd0ac`), its IGW, the NAT (`nat-043adccf5f5b83237`),
> the Route 53 zones, and the ACM cert are **referenced (data sources), never created.**

---

# Who builds what

Everyone builds against the **shared outputs** (the contract) in
`terraform/shared/outputs.tf`, read via `terraform_remote_state`. Split each env
root into `compute.tf` / `data.tf` / `edge.tf` so P2 and P3 don't collide in one file.

## ✅ P1 — Foundation & Network (DONE)
Already on `main`: the state bucket, the `network` module (subnets / route tables /
security groups for staging + prod, referencing the existing VPC + NAT), and
`shared/` which exports the contract below. `bootstrap` also creates the **CI/CD
identity** (the `group5-procal-artifacts` bucket + the per-app Bitbucket OIDC
**deploy** roles `group5-procal-deploy-{maps,dora,boots}-role`, via `modules/ci-oidc`)
— it lives in bootstrap because CI must never manage the identity it assumes.

> **Infra CI does NOT use a `group5-procal-infra-{plan,apply}` role** — those were
> retired. `LearnerRoleBoundary-Ch1` (the mandatory learner boundary) doesn't permit
> route53, so a boundaried role can't run `shared`/`edge` (they data-source/create
> Route 53 records). Instead the **infra pipeline assumes the mentor's
> `learner-atlantis-role`** (no permissions boundary → can do route53/DNS) via
> Bitbucket OIDC. The root `bitbucket-pipelines.yml` has a manual
> `custom: infra-oidc-smoke` pipeline that proves this — it assumes
> `learner-atlantis-role` and runs `terraform init`+`plan` on `shared`.

The `envs/staging` +
`envs/prod` **roots are also scaffolded** — each already reads the shared outputs via
`terraform_remote_state` (as `local.s`) with its own `providers.tf` / `backend.tf`,
so P2/P3 just add `compute.tf` / `data.tf` / `edge.tf` next to the existing `main.tf`.
**Nothing else for P2/P3 to do here** — just consume the outputs and assume the roles.

**Outputs P1 gives you** (`data.terraform_remote_state.shared.outputs.<name>`):

| Output | What it is |
|--------|------------|
| `vpc_id`, `vpc_cidr` | the shared VPC |
| `staging_private_subnet_ids` | staging subnets (2) |
| `prod_public_subnet_ids`, `prod_private_subnet_ids` | prod subnets (2 each) |
| `sg_staging_{maps,dora,rds}_id` | staging security groups |
| `sg_prod_{pubalb,internal_alb,maps,dora,rds}_id` | prod security groups |
| `public_zone_id`, `procal_zone_id`, `private_zone_id` | Route 53 zone ids |
| `maps_certificate_arn` | the ISSUED ACM cert (covers `group5-procal.*` **and** `-api.*`) |
| `ssm_access_policy_arn` | customer-managed SSM policy to attach to instance roles |

## 🔨 P2 — Compute & Delivery
You own the app compute tier and how code gets onto it (no Ansible/Packer → `user_data`).
*(CI/CD auth — the OIDC + deploy roles + artifacts bucket — is already done in P1's `bootstrap`; each app pipeline assumes its `group5-procal-deploy-{app}-role` and pushes artifacts to `s3://group5-procal-artifacts/<svc>/...`.)*

**Files & AWS resources you create:**

| File | Creates |
|------|---------|
| `modules/instance-iam/` | per-service EC2 **IAM role** + **instance profile** (with the `LearnerRoleBoundary-Ch1` boundary) that attaches customer-managed policy ARNs |
| `modules/service-asg/` | prod **launch template** (stock AMI + `user_data`) + **ASG** + **target group** + CPU scaling policy |
| `user-data/maps.sh.tftpl`, `user-data/dora.sh.tftpl` | cloud-init: install runtime (Node 20 / Python 3.12), pull the artifact from `s3://group5-procal-artifacts/<svc>/<sha>`, write + start a systemd unit |
| `envs/staging/compute.tf` | 2 × **`aws_instance`** (maps, dora) — stock AL2023 AMI + `user_data`, no public IP |
| `envs/prod/compute.tf` | maps + dora **ASGs** via `module.service-asg` |

**Stock AMI (replaces baked AMIs):**
```hcl
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}
# use data.aws_ssm_parameter.al2023.value as the instance/launch-template image_id
```

**You read:** `sg_*_id`, `*_subnet_ids`, `ssm_access_policy_arn` (attach to instance roles).
**You hand P3:** each `service-asg` exposes `asg_name` + `target_group_arn` → P3 registers those on the ALBs.
**Done when:** a staging box boots from the stock AMI and self-deploys the app; prod ASGs launch healthy instances.
**Rules:** every role gets `LearnerRoleBoundary-Ch1`; **customer-managed policies only**; instances **≤ t3.medium**; keypair **`Group2-aform-dedrick-keypair`**.

## 🔨 P3 — Data, Edge & Events
You own the database, the front door (ALBs + DNS), and the event backbone.

**Files & AWS resources you create:**

| File | Creates |
|------|---------|
| `modules/data/` | **RDS Postgres** with `manage_master_user_password = true` (AWS owns + rotates the master secret — **no password in state**) + db subnet group + parameter group. Outputs `db_endpoint`, `master_user_secret_arn`. |
| `modules/sns-sqs/` | **SNS topic** + the `group5-procal-shared-boots-notifications` **SQS queue** + **DLQ** + redrive |
| `modules/boots/` (P1 ✅) | the **boots Lambda** (function created with a placeholder zip + `lifecycle.ignore_changes` so the **boots-learner-5 pipeline owns the code** via `update-function-code`) + exec role + SQS **event-source-mapping**. NOT yet wired into envs — the `module "boots"` block in `envs/{staging,prod}/compute.tf` is **commented**, pending the boots SMTP secret. |
| `shared/secrets.tf` (`TODO(P3)`) | **Secrets Manager** container(s) for the per-service app DB creds (empty; filled out-of-band) |
| `envs/staging/data.tf` | staging RDS (Single-AZ) |
| `envs/staging/edge.tf` | **private-zone A records** → each box's private IP (no ALB in staging) |
| `envs/prod/data.tf` | prod RDS |
| `envs/prod/edge.tf` | **public ALB** (HTTPS listener using `maps_certificate_arn`; default→maps, host-rule `group5-procal-api.*`→dora) + **internal ALB** (HTTP `:8000`) + target groups + listeners + **Route 53 alias records** |

**You read:** `*_subnet_ids`, `sg_*_rds_id`, `sg_prod_pubalb_id`, `sg_prod_internal_alb_id`, `public_zone_id`, `private_zone_id`, `maps_certificate_arn`; **plus P2's** `asg_name` + `target_group_arn`.
**Done when:** RDS is up with its managed secret; ALBs route to healthy targets; DNS resolves.

**ACM / Route 53 — important:**
- **Do NOT create an ACM cert.** Reuse `maps_certificate_arn` on the public ALB's HTTPS listener. The internal ALB is HTTP-only → no cert.
- **Do NOT create Route 53 zones.** They're referenced by P1. You only create **records** (A / alias) inside them, using `public_zone_id` / `private_zone_id`.
- **Decide the internal-ALB private zone:** the old name `dora.procal.devopsinstitute.id` currently points at the *mentor's* ALB; the live group5 internal ALB uses `group5-procal-intalb.devopsinstitute.id`. Pick one and ask P1 to data-source + export its `zone_id`.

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
Each P1 config ships native `terraform test` unit suites under its `tests/`
dir. They run **plan-only against a fully mocked AWS provider** — no
credentials, no real resources, no network — so anyone (and CI) can run them:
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
mandatory boundary, and the shape of the outputs contract. P2/P3: add a `tests/`
suite for each new module the same way.

## Apply order
```
cd terraform/bootstrap && terraform init && terraform apply   # state bucket + CI OIDC + artifacts (run ONCE, by a human/SSO admin)
cd ../shared          && terraform init && terraform apply    # (CI can run this onward, assuming learner-atlantis-role)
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
