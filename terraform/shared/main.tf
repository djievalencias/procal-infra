# shared/ — the cross-env root: network + ci-oidc + sns-sqs + observability
# bucket + Route53 zones + Secrets Manager + ops-tier ASGs (grafana, sonarqube).
#
# dev/prod consume the exported vpc/subnet/sg/zone ids via terraform_remote_state.

data "aws_caller_identity" "current" {}

locals {
  tags = {
    Project   = "procal"
    ManagedBy = "terraform"
  }
}

# ---------------------------------------------------------------------------
# Network (one shared VPC, 2 AZs, one NAT).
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

  bitbucket_workspace_uuid   = var.bitbucket_workspace_uuid
  bitbucket_oidc_issuer      = var.bitbucket_oidc_issuer
  bitbucket_oidc_audience    = var.bitbucket_oidc_audience
  bitbucket_oidc_thumbprints = var.bitbucket_oidc_thumbprints
  infra_repo_uuid            = var.infra_repo_uuid
  app_repos                  = var.app_repos
  tags                       = local.tags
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
# Route 53 — public + private hosted zones.
# ---------------------------------------------------------------------------
resource "aws_route53_zone" "public" {
  name = var.public_zone_name
  tags = merge(local.tags, { Name = var.public_zone_name })
}

resource "aws_route53_zone" "private" {
  name = var.private_zone_name

  vpc {
    vpc_id = module.network.vpc_id
  }

  tags = merge(local.tags, { Name = var.private_zone_name })
}

# ---------------------------------------------------------------------------
# Secrets Manager — shared entries. The JWT signing secret is stored ONCE
# (dora issues; backpack/tico validate) to avoid drift. Per-service DB
# passwords + SMTP creds also live here. Values are managed out-of-band.
# ---------------------------------------------------------------------------
locals {
  secrets = ["jwt-signing", "dora", "backpack", "boots", "sonarqube"]
}

resource "aws_secretsmanager_secret" "shared" {
  for_each = toset(local.secrets)
  name     = "mentor-${each.value}-tsim-sm-1"
  tags     = merge(local.tags, { Service = each.value })
}

# ---------------------------------------------------------------------------
# Ops-tier SG (grafana + sonarqube): :3000 / :9000 from the internal ALB.
# Reached over the internal ALB via the private zone (grafana.procal.internal,
# sonarqube.procal.internal).
# ---------------------------------------------------------------------------
resource "aws_security_group" "ops" {
  name        = "group5-procal-sg-ops"
  description = "Ops-tier (grafana, sonarqube) ingress from internal ALB."
  vpc_id      = module.network.vpc_id
  tags        = merge(local.tags, { Name = "group5-procal-sg-ops" })
}

resource "aws_vpc_security_group_ingress_rule" "ops_from_internal_alb" {
  security_group_id            = aws_security_group.ops.id
  ip_protocol                  = "tcp"
  from_port                    = 1024
  to_port                      = 65535
  referenced_security_group_id = module.network.sg_internal_alb_id
  description                  = "Ops services from internal ALB"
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
module "grafana" {
  source = "../modules/service-asg"

  env                 = "shared"
  service             = "grafana"
  vpc_id              = module.network.vpc_id
  vpc_zone_identifier = module.network.private_app_subnet_ids
  security_group_ids  = [aws_security_group.ops.id]
  instance_type       = var.ops_instance_type
  min_size            = 1
  max_size            = 1
  desired_capacity    = 1
  container_port      = 3000
  health_check_path   = "/api/health"
  tags                = local.tags
}

module "sonarqube" {
  source = "../modules/service-asg"

  env                 = "shared"
  service             = "sonarqube"
  vpc_id              = module.network.vpc_id
  vpc_zone_identifier = module.network.private_app_subnet_ids
  security_group_ids  = [aws_security_group.ops.id]
  instance_type       = var.ops_instance_type
  min_size            = 1
  max_size            = 1
  desired_capacity    = 1
  container_port      = 9000
  health_check_path   = "/api/system/status"
  tags                = local.tags
}
