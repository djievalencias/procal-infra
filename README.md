# procal-infra (v2 — Terraform only)

IaC for **group5-procal** on the AWS Learners account (`092201262369`, `ap-southeast-3`).
Terraform only — **no Ansible, no Packer**. Instances boot from a stock Amazon
Linux 2023 AMI + cloud-init `user_data` (no baked AMIs). The full prior design is
preserved on branch **`archive/pre-rewrite`**.

## Layout
```
terraform/
  bootstrap/        # one-time: Terraform state bucket (local state)        [P1]
  modules/
    network/        # subnets, route tables, security groups (staging+prod) [P1]
    instance-iam/   # per-service EC2 role + instance profile               [P2]
    service-asg/    # prod launch template (+user_data) + ASG + target group[P2]
    ci-oidc/        # Bitbucket OIDC roles + artifacts bucket               [P2]
    data/           # RDS (RDS-managed master password) + app secret        [P3]
    sns-sqs/        # event backbone: SNS topic + SQS + DLQ                  [P3]
  shared/           # network + zones/ACM data sources + ssm policy + OUTPUTS[P1]
  envs/staging/     # 2 single EC2 boxes + RDS + DNS (no ALB)            [P2/P3]
  envs/prod/        # maps/dora ASGs + public+internal ALBs + RDS + DNS  [P2/P3]
```
> The shared VPC (`vpc-0a88d76ecbe3bd0ac`), its IGW, the NAT
> (`nat-043adccf5f5b83237`), the Route53 zones, and the ACM cert are all
> **referenced (data sources), never created**.

## Status
- ✅ **Foundation & Network (P1)** — `bootstrap`, `modules/network`, `shared` (done; `terraform validate` clean).
- ⬜ **Compute & Delivery (P2)** — `instance-iam`, `service-asg`, `ci-oidc`, `user_data`, env `compute.tf`.
- ⬜ **Data, Edge & Events (P3)** — `data` (RDS), `sns-sqs`, ALBs, DNS, `secrets`, env `data.tf`/`edge.tf`.

The shared **outputs** in `terraform/shared/outputs.tf` are the integration contract — P2/P3 read them via `terraform_remote_state`.

## Conventions
- Names: `group5-procal-<env>-<role>-<type>` (`-sg` / `-rt` / `-role`); `env` ∈ `staging | prod | shared`.
- Every IAM role carries the `LearnerRoleBoundary-Ch1` boundary; **only customer-managed policies** (AWS-managed attaches are denied).
- Instances ≤ **t3.medium** (account cap); keypair **`Group2-aform-dedrick-keypair`**.

## Apply order
```
cd terraform/bootstrap && terraform init && terraform apply   # creates the state bucket (run once, by a human/SSO admin)
cd ../shared          && terraform init && terraform apply
cd ../envs/staging    && terraform init && terraform apply
cd ../envs/prod       && terraform init && terraform apply
```
The first `shared`/`envs` apply is run by an **SSO admin** (the CI OIDC apply-role doesn't exist until the OIDC module — P2 — is applied).
