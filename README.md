# procal-infra

The single, dedicated repository that owns **everything that isn't application
code** for Procal: all cloud resources (Terraform), all machine-image
definitions (Packer), and all box configuration (Ansible). No app repo
(`dora`, `maps`, `boots`, `procal-services`) contains Terraform or Ansible —
an app repo only knows how to build itself and ask SSM to roll itself out.

Region: **`ap-southeast-3`** (Jakarta). Environments: **`staging` + `prod` only**
(no `dev`). One **shared VPC** spans both, 2 AZs, one shared NAT gateway.

See `../procal-docs/deployment/infrastructure-plan.md` (the build spec) and
`../procal-docs/deployment/cicd.md` (delivery + IaC ownership) for the *why*.

---

## Tooling versions

| Tool | Version |
|---|---|
| Terraform | `>= 1.10` (S3-native state locking via `use_lockfile`) |
| AWS provider | `~> 5.0` |
| Packer | `1.11.x` |

Compute is **x86** end to end: x86_64 AMIs (baked by Packer), x86_64
EC2 instance types, `provided.al2023`/x86_64 Lambdas.

---

## Stack layout

```
procal-infra/
├── bitbucket-pipelines.yml     # the IaC pipeline (validate -> plan -> approve -> apply)
├── terraform/
│   ├── bootstrap/              # ONE-TIME: creates the S3 state bucket (LOCAL state)
│   ├── shared/                 # cross-env foundation: VPC, NAT, DNS zones, SNS,
│   │                           #   OIDC provider + the two CI roles, state bucket policy
│   ├── modules/                # reusable, env-agnostic building blocks
│   │   ├── network/            #   VPC, subnets, IGW, NAT, route tables, endpoints, SGs
│   │   ├── data/               #   RDS (database-per-service), SQS+DLQ, SNS subscriptions
│   │   ├── service-asg/        #   launch template (AMI from SSM) + ASG + TG + scaling
│   │   ├── sns-sqs/            #   topic + per-consumer queue + DLQ + redrive
│   │   └── ci-oidc/            #   Bitbucket OIDC provider, procal-infra-plan / -apply roles
│   └── envs/
│       ├── staging/            # staging composition + tfvars (single-AZ RDS)
│       └── prod/               # prod composition + tfvars (Multi-AZ RDS, larger sizes)
├── packer/                     # one *.pkr.hcl per service stack (x86_64 golden AMIs)
└── ansible/
    ├── roles/                  # common (OS hardening + Alloy agent), per-service runtimes
    └── playbooks/              # run BY Packer as the provisioner — no live boxes, no app code
```

Three Terraform **roots** carry remote state, applied in order:

| Root | Backend state key | What it owns |
|---|---|---|
| `terraform/shared` | `procal/shared/terraform.tfstate` | VPC, NAT, DNS zones, SNS topic, OIDC provider + CI roles — the things both envs share |
| `terraform/envs/staging` | `procal/staging/terraform.tfstate` | staging RDS (single-AZ), ASGs, ALBs, Lambdas, queues, secrets |
| `terraform/envs/prod` | `procal/prod/terraform.tfstate` | prod RDS (**Multi-AZ**), ASGs, ALBs, Lambdas, queues, secrets |

`bootstrap/` is the exception: it uses **local state** because it creates the
bucket the other three roots back onto.

All roots use the S3 backend with **S3-native locking** (no DynamoDB):

```hcl
terraform {
  backend "s3" {
    bucket       = "group5-procal-bucket"
    key          = "procal/<root>/terraform.tfstate"
    region       = "ap-southeast-3"
    encrypt      = true
    use_lockfile = true   # S3 conditional-write lock; DynamoDB no longer needed (TF >= 1.10)
  }
}
```

---

## Bootstrap order (clean account)

The state bucket must exist before any S3-backed root can `init`. So, once,
**by a human**:

1. **Run `custom: bootstrap`** from the Bitbucket UI (Pipelines -> Run pipeline
   -> `bootstrap`). It applies `terraform/bootstrap/` with **local state** and
   creates `group5-procal-bucket` (versioned, encrypted, public-access-blocked,
   TLS-only policy). This is the only step that ever runs with local state.
2. From then on every other root uses the S3 backend created in step 1.

> Chicken-and-egg note: the very first run assumes the OIDC provider and CI
> roles already exist. On a truly empty account, a human/bootstrap identity
> applies `terraform/shared` (which contains the OIDC provider + the two roles)
> using temporary admin credentials once; thereafter the pipeline's OIDC roles
> take over and no human credentials are needed again.

---

## Apply order: shared -> staging -> prod

Dependencies flow downhill — the envs reference the shared VPC, DNS zones, SNS
topic, and CI roles via remote-state outputs — so the pipeline applies them
**sequentially** in that order:

```
apply shared   ->   apply staging   ->   apply prod (manual gate)
```

`shared` must land first (envs read its outputs); `staging` proves a change before
`prod`; `prod` is gated behind a manual click.

---

## The two OIDC roles (no stored keys)

Pipelines authenticate to AWS with **OpenID Connect** — there are zero
long-lived AWS keys in Bitbucket. The `ci-oidc` module provisions the Bitbucket
OIDC identity provider and **two** least-privilege roles, split by blast radius:

| Role | Assumed by | Permissions |
|---|---|---|
| **`procal-infra-plan`** | every `validate` / `plan` step | **read-only**: `Describe*`/`Get*`/`List*` across the estate + read state bucket. Cannot mutate anything — safe to run on PRs and feature branches. |
| **`procal-infra-apply`** | every `apply` step + `bootstrap` + `bake-amis` | **read/write**: create/update/delete the managed resources, write state, `ssm:PutParameter` under `/group5-procal/*`, run Packer (`ec2:*Image*`, etc.). |

Each step sets `oidc: true`, writes `$BITBUCKET_STEP_OIDC_TOKEN` to a token
file, and points the AWS provider at the role via `AWS_ROLE_ARN` +
`AWS_WEB_IDENTITY_TOKEN_FILE` (the provider then does
`sts:AssumeRoleWithWebIdentity` itself). Role ARNs come from Bitbucket repo
variables `$PLAN_ROLE_ARN` / `$APPLY_ROLE_ARN`.

---

## Packer -> SSM -> Terraform AMI handoff

App code is **never** baked into an AMI. The golden AMI carries only the
runtime, the Grafana **Alloy** agent, and the systemd unit files (configured by
the Ansible playbooks, run as the Packer provisioner). The image id reaches
Terraform through SSM Parameter Store — the three never call each other
directly:

```
custom: bake-amis  (manual)
   │  packer init/validate/build  (per service: maps, dora)
   │  -> golden x86_64 AMI + packer manifest (manifest-<svc>.json)
   ▼
aws ssm put-parameter  /group5-procal/<env>/ami/<service>  =  ami-xxxxxxxx
   ▼
terraform plan/apply  (service-asg module)
   data "aws_ssm_parameter" "ami" { name = "/group5-procal/${env}/ami/${service}" }
   -> launch template image_id  -> ASG rolls instances onto the new AMI
```

So baking an image and rolling it out are decoupled: `bake-amis` publishes the
id; the next Terraform `plan` simply observes the changed SSM value and proposes
the launch-template update. Rebuilds are rare (only runtime/agent/unit changes);
app releases ride the SSM `send-command` path in each app repo, not an AMI bake.

---

## Branch model

| Branch / event | Pipeline | Applies? |
|---|---|---|
| **pull-requests** (`**`) | validate -> plan (shared, staging, prod) | **no** — diff shown in PR only |
| **`feature/*`** | validate -> plan (shared, staging, prod) | **no** |
| **`main`** | validate -> plan all -> **apply shared -> apply staging -> (manual) apply prod** | yes |

- `validate` is offline (`terraform fmt -check -recursive`, per-root
  `init -backend=false && validate`, plus `tflint`, `tfsec`, `checkov`,
  `ansible-lint`, `packer validate`) and needs no cloud access.
- `plan` steps run under **`procal-infra-plan`** and save the binary plan
  (`tfplan`) as a Bitbucket **artifact**.
- `apply` steps run under **`procal-infra-apply`** and consume that exact
  saved `tfplan` (`terraform apply tfplan`) — no plan/apply drift.
- **prod apply is `trigger: manual`** and tied to the Bitbucket
  **`production`** deployment environment; nothing reaches prod without a click.

---

## Manual pipelines

| Pipeline | When | What |
|---|---|---|
| `custom: bootstrap` | once, clean account | create the S3 state bucket (local state) |
| `custom: bake-amis` | when runtime/agent/unit files change | Packer build per service -> publish AMI ids to `/group5-procal/<env>/ami/<service>` in SSM |

---

## Local usage (reference)

The pipeline runs all gates in CI. Locally you can mirror them per root:

```sh
terraform fmt -recursive
terraform -chdir=terraform/shared       init   # real S3 backend
terraform -chdir=terraform/shared       plan
terraform -chdir=terraform/envs/staging plan
```

Run `bootstrap/` only when standing up a brand-new account.
