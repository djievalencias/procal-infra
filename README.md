# procal-infra (v2 — Terraform-first)

IaC for **group5-procal** on the AWS Learners account (`092201262369`, `ap-southeast-3`).
**Terraform-first**: Terraform owns the VPC/instances/ASGs/data/edge; the
`maps`/`dora` **app layer is provisioned and deployed by Ansible**, with
**Packer** for the prod golden AMI. Staging runs a **stock Ubuntu 22.04 LTS
AMI** provisioned by an SSM push of `playbooks/site.yml`; prod ASGs boot a
**Packer-baked `group5-procal-app` AMI** and self-deploy the app at boot. The
full prior design is preserved on branch **`archive/pre-rewrite`** (good to
copy patterns from).

Everything below is **applied and live** — `bootstrap`, `shared` (self-owned
VPC + OpenVPN box), and both env stacks. The OpenVPN install is wired into the
`shared-deploy` pipeline (idempotent; re-run it after any apply that recreates
the box).

## Layout
```
terraform/
  bootstrap/        # one-time (human): state bucket + CI OIDC + artifacts
  modules/
    network/        # subnets, route tables, security groups (staging+prod)
    ci-oidc/        # artifacts bucket + per-app deploy roles (called by bootstrap)
    instance-iam/   # per-service EC2 role + instance profile (+ boundary)
    instance/       # single EC2 instance (Ubuntu 22.04) — used by staging
    service-asg/    # launch template (Ubuntu 22.04) + ASG + target group
    boots/          # boots Lambda (placeholder zip) + exec role + SQS event-source
    data/           # RDS (RDS-managed master password)
    sns-sqs/        # event backbone: SNS topic + SQS + DLQ
    secrets/        # per-service app-cred Secrets Manager containers
    acm-cert/       # ACM cert + DNS validation records (used by envs/prod/edge.tf)
    s3/             # generic hardened S3 bucket (versioning/SSE/public-access-block)
  shared/           # network + zones/ACM data sources + ssm/per-svc IAM + vpn.tf + OUTPUTS
  envs/staging/     # compute / data / events / secrets / iam / edge (.tf)
  envs/prod/        # compute / data / events / secrets / iam / edge (.tf)
ansible/            # the app layer: roles + playbooks, consumed by SSM push AND Packer (see below)
packer/             # app.pkr.hcl — bakes the prod golden `group5-procal-app` AMI via bake.yml
docs/               # ansible-pipeline-runbook.md (operations) · adr/ (decisions) · design notes
.claude/            # shared Claude Code project config: skills (docs-sync) + hooks
```
> The procal **VPC is self-owned** (`10.20.0.0/16`): the `network` module creates
> the VPC + IGW + a single NAT gateway + subnets/route tables + security groups,
> plus a `mgmt-public` subnet that hosts the NAT and a dedicated **OpenVPN** box
> (in `shared/vpn.tf`) — the OpenVPN client CIDR (`10.8.0.0/24`) is the new
> `staging_vpn_cidr`. Only the public `devopsinstitute.id` Route 53 zone is
> **referenced (data source)** — `terraform/shared/main.tf` **creates** the
> `procal.devopsinstitute.id` zone and the split-horizon **private** zone, and
> `envs/prod/edge.tf` **creates** the two ALB ACM certs via `modules/acm-cert`.

---

# Who builds what

Everyone builds against the **shared outputs** (the contract) in
`terraform/shared/outputs.tf`, read via `terraform_remote_state`. Each env
root is split into `compute.tf` / `data.tf` / `events.tf` / `secrets.tf` /
`iam.tf` / `edge.tf` so the compute and data/edge layers don't collide in one
file.

## Foundations & network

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
so the compute/data/edge layers just add `compute.tf` / `data.tf` / `edge.tf`
next to the existing `main.tf`.

**Outputs the contract gives you** (`data.terraform_remote_state.shared.outputs.<name>`):

| Output | What it is |
|--------|------------|
| `vpc_id`, `vpc_cidr` | the self-owned procal VPC (`10.20.0.0/16`) |
| `staging_private_subnet_ids` | staging subnets (2) |
| `prod_public_subnet_ids`, `prod_private_subnet_ids` | prod subnets (2 each) |
| `sg_staging_{maps,dora,rds}_id` | staging security groups |
| `sg_prod_{pubalb,internal_alb,maps,dora,rds}_id` | prod security groups |
| `public_zone_id`, `procal_zone_id`, `private_zone_id` | Route 53 zone ids |
| `ssm_access_policy_arn` | customer-managed SSM policy to attach to instance roles |
| `s3_read_policy_arns` | map `{maps,dora,boots}` → per-service artifact-bucket read policy ARN |

## Compute & delivery

The app compute tier and how code gets onto it (see the preamble: Ansible
provisions, `user_data`/`procal-boot.service` self-deploys).
*(CI/CD auth — the OIDC + deploy roles + artifacts bucket — lives in `bootstrap`; each app pipeline assumes its `group5-procal-deploy-{app}-role` and pushes artifacts to `s3://group5-procal-artifacts/<svc>/...`.)*

**Files & AWS resources:**

| File | Creates |
|------|---------|
| `modules/instance-iam/` | per-service EC2 **IAM role** + **instance profile** (with the `LearnerRoleBoundary-Ch1` boundary) that attaches customer-managed policy ARNs |
| `modules/instance/` | a single **`aws_instance`** (Ubuntu 22.04, IMDSv2-required, AMI-pinned via `ignore_changes`, encrypted gp3 root, optional `source_dest_check=false` for routing boxes) — used by **staging**, the shared boxes, and the **OpenVPN** box |
| `modules/service-asg/` | **launch template** (Ubuntu 22.04 + optional `user_data`) + **ASG** (registered to its target group) + **target group** + scaling policy — used by **prod** |
| `envs/staging/compute.tf` | 2 × `module.instance` (maps `t3.small`, dora `t3.micro`) in the staging private subnet, no public IP |
| `envs/prod/compute.tf` | maps + dora **ASGs** via `module.service-asg` (`t3.micro`, app_port 5173 / 8000) |

**AMI:** staging instances data-source the latest **stock Ubuntu 22.04 LTS**
image from Canonical (owner `099720109477`) via `data.aws_ami.ubuntu`; prod
ASGs boot the Packer-baked `group5-procal-app` AMI (itself built from that same
stock Jammy source — see the app-layer section below).

**Contract:** compute reads `sg_*_id`, `*_subnet_ids`, `s3_read_policy_arns`,
`ssm_access_policy_arn` (attached to instance roles via `instance-iam`), and
each `service-asg` exposes `asg_name` + `target_group_arn`, which the edge
layer registers on the ALBs.

**Self-deploy:** both env `compute.tf` files pass `user_data` to the
compute modules; `procal-boot.service` self-deploys the app at boot from the S3
artifact (`s3://group5-procal-artifacts/<app>/<sha>.tar.gz`), keyed off the SSM
`/group5-procal/<env>/<app>/current-sha` pointer.

**Rules:** every role gets `LearnerRoleBoundary-Ch1`; **customer-managed policies only**; instances **≤ t3.medium**; keypair **`Group2-aform-dedrick-keypair`**.

## Data, edge & events

The database, the front door (ALBs + DNS), and the event backbone.

**Files & AWS resources:**

| File | Creates |
|------|---------|
| `modules/data/` | **RDS Postgres** with `manage_master_user_password = true` (AWS owns + rotates the master secret — **no password in state**) + db subnet group + parameter group (`-pg`). Outputs `db_endpoint`, `master_user_secret_arn`. |
| `modules/sns-sqs/` | **SNS topic** + the boots-notifications **SQS queue** + **DLQ** + redrive (generic, `for_each`-driven) |
| `modules/secrets/` | per-service **Secrets Manager** containers (generic, `for_each`-driven) |
| `modules/boots/` | the **boots Lambda** (placeholder zip + `lifecycle.ignore_changes` so **boots-learner-5** owns the code via `update-function-code`) + exec role + SQS **event-source-mapping** — wired into both envs' `compute.tf` off `module.events`' queue |
| `envs/{staging,prod}/data.tf` | staging RDS (Single-AZ) / prod RDS (deletion-protected, 14-day backups) |
| `envs/{staging,prod}/events.tf` | the SNS/SQS/DLQ event backbone via `module.sns-sqs` |
| `envs/{staging,prod}/secrets.tf` | the per-service secret containers via `module.secrets` |
| `envs/prod/edge.tf` | **public ALB** (HTTPS via ACM certs created by `modules/acm-cert`; default→maps, host-rule `group5-procal-api.*`→dora) + **internal ALB** + target groups + listeners + **Route 53 records** |
| `envs/staging/edge.tf` | **private-zone A records** → each box's private IP (no ALB in staging) |

**Contract:** this layer reads `*_subnet_ids`, `sg_*_rds_id`, `sg_prod_pubalb_id`,
`sg_prod_internal_alb_id`, `public_zone_id`, `private_zone_id`; plus compute's
`asg_name` + `target_group_arn`.

**ACM / Route 53 — important:**
- **ACM certs are created by `modules/acm-cert` in `envs/prod/edge.tf`** (the maps cert for the public ALB's HTTPS listener and the intalb cert, with DNS validation). The old shared `maps_certificate_arn` output was removed.
- **Do NOT create Route 53 zones in env roots** beyond what's there. The main zones are created/referenced by `shared/`; env roots create **records** (A / alias) inside them, using `public_zone_id` / `private_zone_id`. The one exception is the internal ALB's dedicated private zone `group5-procal-intalb.devopsinstitute.id`, created in `envs/prod/edge.tf` alongside its alias record.

---

## The app layer (Ansible + Packer)

Terraform stops at the instance; everything on the box is Ansible. The roles
are connection-agnostic and consumed **two ways** (details in
[`docs/ansible-pipeline-runbook.md`](docs/ansible-pipeline-runbook.md);
vocabulary in [`CONTEXT.md`](CONTEXT.md)):

- **Staging** — a stock Ubuntu 22.04 AMI, provisioned *and* deployed live by an
  SSM push of `playbooks/site.yml` (the `staging-deploy` pipeline; the
  `community.aws.aws_ssm` connection needs no inbound network path). Staging
  has no ALB, so nginx terminates TLS with a **self-signed cert** (Let's
  Encrypt can't validate the private zone; the iOS app trusts it / adds an ATS
  exception).
- **Prod** — `packer/app.pkr.hcl` bakes the `group5-procal-app` AMI (the
  `prod-bake` pipeline) by running `playbooks/bake.yml` — same provision roles,
  **no nginx** (the ALB fronts prod) and **no app code**. The app arrives by
  artifact pull: at boot, `procal-boot.service` reads the SSM
  `/group5-procal/<env>/<app>/current-sha` pointer and pulls
  `s3://group5-procal-artifacts/<app>/<sha>.tar.gz`; fleet redeploys are pushed
  deploy-only via `playbooks/deploy.yml` (the `prod-deploy` pipeline).

**Roles** (`ansible/roles/`):

| Role | Does |
|------|------|
| `base` | common OS baseline (packages, hardening, SSM prereqs) |
| `alloy` | Grafana Alloy agent — ships logs/metrics/traces to the observability box |
| `maps` / `dora` | per-app runtime + systemd unit (Node for maps, Python for dora) |
| `deploy` | the deploy machinery: `pull-and-restart.sh` + `procal-boot.service` |
| `nginx` | TLS reverse proxy (staging apps + the shared web UIs) |
| `selfsigned_cert` / `certbot` | cert issuance: self-signed (private-zone hosts) vs Let's Encrypt (public hosts, e.g. Atlantis) |
| `openvpn` | the OpenVPN server on the mgmt box (PKI + client profiles, `creates:`-guarded) |
| `grafana` | observability backend (Grafana + Loki + Mimir + Tempo) |
| `sonarqube` | SonarQube code-quality server |
| `atlantis` | the Atlantis PR-automation box (behind nginx + certbot) |
| `bitbucket_runner` / `gitea_runner` | self-hosted CI runner toolchains |

**Playbooks** (`ansible/playbooks/`, all run against the `aws_ec2` dynamic
inventory — groups `env_*` / `svc_*` from instance tags, always scope with
`--limit`):

| Playbook | Does |
|----------|------|
| `site.yml` | full provision + deploy sweep (apps, nginx, grafana/sonarqube web frontends, alert-agent) — staging's one-shot |
| `bake.yml` | the Packer provision run: base + deploy + alloy + maps + dora, no nginx, no app code |
| `deploy.yml` | deploy-only push: pull the current artifact + restart, nothing else |
| `openvpn.yml` | provision the OpenVPN server (idempotent, never rotates PKI) |
| `sonarqube.yml` | provision the SonarQube box |
| `atlantis.yml` | provision Atlantis behind nginx with a certbot cert |
| `bitbucket-runner.yml` / `gitea-runner.yml` | provision the self-hosted CI runners |

Each core role has a **Molecule test suite** (`base`, `deploy`, `maps`, `dora`,
`sonarqube`, `nginx`, `grafana`, `alloy`, `alert_agent`) — they run in the PR
pipeline's cloud `molecule` step (the one step not on the self-hosted runner:
it needs privileged docker-in-docker).

---

## Conventions
- Names: `group5-procal-<env>-<role>-<type>` (`-sg` / `-rt` / `-role`); `env` ∈ `staging | prod | shared`.
- Every IAM role carries `LearnerRoleBoundary-Ch1`; **only customer-managed policies** (AWS-managed attaches are denied).
- Instances ≤ **t3.medium** (account cap); keypair **`Group2-aform-dedrick-keypair`**.
- Commit `*.tfvars.example` only — real `*.tfvars` are gitignored. Don't commit secrets.

## Tests

Nearly every Terraform config ships a native `terraform test` unit suite under
its `tests/` dir (`network`, `ci-oidc`, `bootstrap`, `shared`, `boots`, `data`,
`s3`, `service-asg`, `secrets`, `sns-sqs`, `instance`, `instance-iam`). They run
**against a fully mocked AWS provider** (mostly `plan`; a couple of network
assertions use a mocked `apply` for computed ids) — no credentials, no real
resources, no network — so anyone (and the PR pipeline) can run them:
```
cd terraform/modules/network && terraform init -backend=false && terraform test
```
They assert the things that must not silently drift: subnet count/CIDRs, NAT
routing, that only the public ALB is internet-facing (and only on 80/443),
that RDS only takes 5432 from dora, that staging app ports stay VPN-locked
(instances are SSM-only — there is no SSH ingress to assert),
the state bucket's versioning/SSE/public-access hardening, the OIDC role names +
mandatory boundary, and the shape of the outputs contract.

The `s3`, `sns-sqs`, and `instance-iam` modules additionally have **real-AWS
integration suites** (`tests/integration/`), run on demand via the manual
`integration-tests` pipeline (they create and destroy real resources). Ansible
roles are covered by Molecule (see the app-layer section).

## Apply order
```
cd terraform/bootstrap && terraform init && terraform apply   # state bucket + CI OIDC + artifacts (run ONCE, by a human/SSO admin)
cd ../shared          && terraform init && terraform apply    # network + zones/ACM + IAM policies + outputs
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
