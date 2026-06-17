# shared/ — the cross-env root: network + ci-oidc + sns-sqs + observability
# bucket + Route53 zone references + Secrets Manager + shared IAM policies +
# ops-tier ASGs (grafana, sonarqube).
#
# staging/prod consume the exported vpc/subnet/sg/zone ids + policy/secret arns
# via terraform_remote_state.

data "aws_caller_identity" "current" {}

locals {
  tags = {
    Project   = "procal"
    ManagedBy = "terraform"
  }
}

# ---------------------------------------------------------------------------
# Network — references the shared learner VPC/IGW/NAT and provisions per-env
# subnets/route-tables/SGs (staging + prod). Takes only `tags`.
# ---------------------------------------------------------------------------
module "network" {
  source = "../modules/network"
  tags   = local.tags
}

# ---------------------------------------------------------------------------
# Bitbucket OIDC + CI roles + artifacts bucket.
# ---------------------------------------------------------------------------
module "ci_oidc" {
  source = "../modules/ci-oidc"

  bitbucket_workspace_uuid = var.bitbucket_workspace_uuid
  bitbucket_oidc_issuer    = var.bitbucket_oidc_issuer
  bitbucket_oidc_audience  = var.bitbucket_oidc_audience
  infra_repo_uuid          = var.infra_repo_uuid
  app_repos                = var.app_repos
  tags                     = local.tags
}

# ---------------------------------------------------------------------------
# Event backbone. The shared SNS topic + per-consumer SQS/DLQ live here so both
# envs (and the projector/boots Lambdas in each) reference one backbone.
# (env="shared" gives a single procal-shared-procal-domain-events topic.)
# ---------------------------------------------------------------------------
module "messaging" {
  source = "../modules/sns-sqs"
  env    = "shared"
  tags   = local.tags
}

# ---------------------------------------------------------------------------
# Shared customer-managed IAM policies. AWS-managed attaches are denied in the
# learner account, so the env roots attach these to their per-service instance
# roles instead.
# ---------------------------------------------------------------------------

# SSM core: lets Session Manager + parameter reads work on the instances.
resource "aws_iam_policy" "ssm_access" {
  name        = "group5-procal-ssm-access-policy"
  description = "SSM core access for procal instance roles (Session Manager + parameters)."
  tags        = merge(local.tags, { Name = "group5-procal-ssm-access-policy" })

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "SsmCore"
        Effect = "Allow"
        Action = [
          "ssm:UpdateInstanceInformation",
          "ssm:GetParameter",
          "ssm:GetParameters",
          "ssm:GetParametersByPath",
          "ssmmessages:CreateControlChannel",
          "ssmmessages:CreateDataChannel",
          "ssmmessages:OpenControlChannel",
          "ssmmessages:OpenDataChannel",
          "ec2messages:AcknowledgeMessage",
          "ec2messages:DeleteMessage",
          "ec2messages:FailMessage",
          "ec2messages:GetEndpoint",
          "ec2messages:GetMessages",
          "ec2messages:SendReply"
        ]
        Resource = "*"
      }
    ]
  })
}

# Artifacts: read-only access to the build-artifacts bucket (instance pulls).
resource "aws_iam_policy" "artifacts" {
  name        = "group5-procal-artifacts-policy"
  description = "Read-only access to the group5-procal-artifacts bucket for instance roles."
  tags        = merge(local.tags, { Name = "group5-procal-artifacts-policy" })

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ArtifactsRead"
        Effect = "Allow"
        Action = ["s3:GetObject", "s3:ListBucket"]
        Resource = [
          "arn:aws:s3:::group5-procal-artifacts",
          "arn:aws:s3:::group5-procal-artifacts/*"
        ]
      }
    ]
  })
}

# ---------------------------------------------------------------------------
# Observability S3 bucket (Loki / Mimir / Tempo object storage on the ops host).
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "observability" {
  bucket = "group5-procal-observability"
  tags   = merge(local.tags, { Name = "group5-procal-observability" })
}

resource "aws_s3_bucket_versioning" "observability" {
  bucket = aws_s3_bucket.observability.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "observability" {
  bucket = aws_s3_bucket.observability.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "observability" {
  bucket                  = aws_s3_bucket.observability.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "observability" {
  bucket = aws_s3_bucket.observability.id
  rule {
    id     = "expire-old-chunks"
    status = "Enabled"
    filter {}
    expiration {
      days = 90
    }
  }
}

# ---------------------------------------------------------------------------
# Route 53 — existing hosted zones are REFERENCED (data sources), never created.
# Public:  devopsinstitute.id, procal.devopsinstitute.id
# Private: private.devopsinstitute.id, dora.procal.devopsinstitute.id
# ---------------------------------------------------------------------------
data "aws_route53_zone" "public" {
  name         = "devopsinstitute.id"
  private_zone = false
}

data "aws_route53_zone" "procal" {
  name         = "procal.devopsinstitute.id"
  private_zone = false
}

data "aws_route53_zone" "private" {
  name         = "private.devopsinstitute.id"
  private_zone = true
}

data "aws_route53_zone" "dora_private" {
  name         = "dora.procal.devopsinstitute.id"
  private_zone = true
}

# ---------------------------------------------------------------------------
# Secrets Manager — per-env app DB credentials (the per-service `dora` role
# password, set by the post-apply bootstrap). The MASTER password is RDS-managed
# (see modules/data) and lives in its own AWS-owned secret. Values here are
# populated out-of-band; the env roots' instance roles read them via the
# group5-procal-${env}-secret-manager-policy.
# ---------------------------------------------------------------------------
resource "aws_secretsmanager_secret" "rds" {
  for_each = toset(["staging", "prod"])
  name     = "group5-procal-${each.key}-rds-sm"
  tags     = merge(local.tags, { Name = "group5-procal-${each.key}-rds-sm", Environment = each.key })
}

# ---------------------------------------------------------------------------
# Ops-tier SG (grafana + sonarqube): :3000 / :9000 reachable from within the
# VPC (the old internal-ALB SG no longer exists; scope ingress to the VPC CIDR).
# ---------------------------------------------------------------------------
resource "aws_security_group" "ops" {
  name        = "group5-procal-shared-ops-sg"
  description = "Ops-tier (grafana, sonarqube) ingress from within the VPC."
  vpc_id      = module.network.vpc_id
  tags        = merge(local.tags, { Name = "group5-procal-shared-ops-sg" })
}

resource "aws_vpc_security_group_ingress_rule" "ops_from_vpc" {
  security_group_id = aws_security_group.ops.id
  ip_protocol       = "tcp"
  from_port         = 1024
  to_port           = 65535
  cidr_ipv4         = module.network.vpc_cidr
  description       = "Ops services from within the VPC"
}

resource "aws_vpc_security_group_egress_rule" "ops_all" {
  security_group_id = aws_security_group.ops.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# ---------------------------------------------------------------------------
# Ops-tier ASGs via the reusable service-asg module (min/max 1 for self-heal).
# AMIs resolve from /procal/shared/ami/<service>.
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# Grafana + LGTM "obs" box — single instance running Grafana + Loki + Mimir +
# Tempo (native, systemd), writing to the group5-procal-observability bucket.
# Reached at grafana.private.devopsinstitute.id; the Alloy agents on every box
# ship logs/metrics here. AMI baked by packer/grafana.pkr.hcl.
# ---------------------------------------------------------------------------
resource "aws_iam_policy" "observability_rw" {
  name        = "group5-procal-observability-rw-policy"
  description = "Read/write the observability bucket (Loki/Mimir/Tempo object storage)."
  tags        = merge(local.tags, { Name = "group5-procal-observability-rw-policy" })

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetBucketLocation"]
        Resource = aws_s3_bucket.observability.arn
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${aws_s3_bucket.observability.arn}/*"
      }
    ]
  })
}

resource "aws_secretsmanager_secret" "grafana" {
  name = "group5-procal-grafana-sm"
  tags = merge(local.tags, { Name = "group5-procal-grafana-sm", Environment = "shared" })
}

resource "aws_iam_policy" "grafana_secret" {
  name        = "group5-procal-grafana-secret-policy"
  description = "Read the Grafana admin-password secret."
  tags        = merge(local.tags, { Name = "group5-procal-grafana-secret-policy" })

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = "${aws_secretsmanager_secret.grafana.arn}*"
      }
    ]
  })
}

module "grafana_iam" {
  source  = "../modules/instance-iam"
  env     = "shared"
  service = "grafana"
  policy_arns = [
    aws_iam_policy.ssm_access.arn,
    aws_iam_policy.observability_rw.arn,
    aws_iam_policy.grafana_secret.arn,
  ]
  tags = local.tags
}

data "aws_ssm_parameter" "grafana_ami" {
  name = "/group5-procal/shared/ami/grafana"
}

resource "aws_instance" "grafana" {
  ami                    = data.aws_ssm_parameter.grafana_ami.value
  instance_type          = var.ops_instance_type
  subnet_id              = element(module.network.prod_private_subnet_ids, 0)
  vpc_security_group_ids = [aws_security_group.ops.id]
  iam_instance_profile   = module.grafana_iam.instance_profile_name

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  tags = merge(local.tags, {
    Name    = "group5-procal-grafana"
    service = "grafana"
    env     = "shared"
  })
}

resource "aws_route53_record" "grafana" {
  zone_id = data.aws_route53_zone.private.zone_id
  name    = "grafana.private.devopsinstitute.id"
  type    = "A"
  ttl     = 60
  records = [aws_instance.grafana.private_ip]
}

# ---------------------------------------------------------------------------
# SonarQube — single instance (stateful: a persistent EBS data volume survives
# replacement) reached at sonarqube.private.devopsinstitute.id from the in-VPC
# runner + VPN browsers. AMI baked by packer/sonarqube.pkr.hcl.
# ---------------------------------------------------------------------------
data "aws_ssm_parameter" "sonarqube_ami" {
  name = "/group5-procal/shared/ami/sonarqube"
}

module "sonarqube_iam" {
  source      = "../modules/instance-iam"
  env         = "shared"
  service     = "sonarqube"
  policy_arns = [aws_iam_policy.ssm_access.arn]
  tags        = local.tags
}

resource "aws_instance" "sonarqube" {
  ami                    = data.aws_ssm_parameter.sonarqube_ami.value
  instance_type          = var.ops_instance_type
  subnet_id              = element(module.network.prod_private_subnet_ids, 0)
  vpc_security_group_ids = [aws_security_group.ops.id]
  iam_instance_profile   = module.sonarqube_iam.instance_profile_name

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  tags = merge(local.tags, {
    Name    = "group5-procal-sonarqube"
    service = "sonarqube"
    env     = "shared"
  })
}

resource "aws_ebs_volume" "sonarqube_data" {
  availability_zone = aws_instance.sonarqube.availability_zone
  size              = var.sonarqube_data_volume_size
  type              = "gp3"
  encrypted         = true
  tags              = merge(local.tags, { Name = "group5-procal-sonarqube-data" })
}

resource "aws_volume_attachment" "sonarqube_data" {
  device_name = "/dev/sdf" # AL2023/Nitro surfaces this as /dev/nvme1n1
  volume_id   = aws_ebs_volume.sonarqube_data.id
  instance_id = aws_instance.sonarqube.id
}

resource "aws_route53_record" "sonarqube" {
  zone_id = data.aws_route53_zone.private.zone_id
  name    = "sonarqube.private.devopsinstitute.id"
  type    = "A"
  ttl     = 60
  records = [aws_instance.sonarqube.private_ip]
}

# ---------------------------------------------------------------------------
# CI runner — a single in-VPC EC2 hosting one Bitbucket SHELL runner agent per
# app repo (maps/dora/boots) + the SonarScanner CLI, so CI can reach the private
# SonarQube. Egress-only (the agent dials OUT to Bitbucket). Registration creds
# live in group5-procal-ci-runner-sm — TF owns the EMPTY container; you populate
# the value out-of-band after apply, and the agents self-register.
# ---------------------------------------------------------------------------
resource "aws_security_group" "ci_runner" {
  name        = "group5-procal-shared-ci-runner-sg"
  description = "CI runner: egress-only (outbound to Bitbucket + SonarQube)."
  vpc_id      = module.network.vpc_id
  tags        = merge(local.tags, { Name = "group5-procal-shared-ci-runner-sg" })
}

resource "aws_vpc_security_group_egress_rule" "ci_runner_all" {
  security_group_id = aws_security_group.ci_runner.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_secretsmanager_secret" "ci_runner" {
  name = "group5-procal-ci-runner-sm"
  tags = merge(local.tags, { Name = "group5-procal-ci-runner-sm", Environment = "shared" })
}

resource "aws_iam_policy" "ci_runner_secret" {
  name        = "group5-procal-ci-runner-secret-policy"
  description = "Read the Bitbucket runner registration secret."
  tags        = merge(local.tags, { Name = "group5-procal-ci-runner-secret-policy" })

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:GetSecretValue"]
        Resource = "${aws_secretsmanager_secret.ci_runner.arn}*"
      }
    ]
  })
}

module "ci_runner_iam" {
  source  = "../modules/instance-iam"
  env     = "shared"
  service = "ci-runner"
  policy_arns = [
    aws_iam_policy.ssm_access.arn,
    aws_iam_policy.ci_runner_secret.arn,
  ]
  tags = local.tags
}

data "aws_ssm_parameter" "ci_runner_ami" {
  name = "/group5-procal/shared/ami/ci-runner"
}

resource "aws_instance" "ci_runner" {
  ami                    = data.aws_ssm_parameter.ci_runner_ami.value
  instance_type          = var.ci_runner_instance_type
  subnet_id              = element(module.network.prod_private_subnet_ids, 0)
  vpc_security_group_ids = [aws_security_group.ci_runner.id]
  iam_instance_profile   = module.ci_runner_iam.instance_profile_name

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  tags = merge(local.tags, {
    Name    = "group5-procal-ci-runner"
    service = "ci-runner"
    env     = "shared"
  })
}
