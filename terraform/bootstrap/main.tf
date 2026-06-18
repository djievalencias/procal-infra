# bootstrap/ — one-time, LOCAL state (see providers.tf: no backend block).
#
# Creates the S3 bucket that backs every other Terraform config's
# `backend "s3"` (with use_lockfile = true; NO DynamoDB lock table —
# S3-native conditional-write locking, Terraform >= 1.10).
#
# Apply this ONCE by a human/bootstrap identity, before anything else:
#   cd bootstrap && terraform init && terraform apply
# Thereafter the local terraform.tfstate here can be committed or
# migrated into the bucket it just created.

locals {
  # Confluence-specified Terraform state bucket name.
  state_bucket = "group5-procal-tfbucket"
}

resource "aws_s3_bucket" "tfstate" {
  bucket = local.state_bucket

  tags = {
    Name = local.state_bucket
  }
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# TLS-only bucket policy: deny any request not over HTTPS.
data "aws_iam_policy_document" "tfstate_tls_only" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    resources = [
      aws_s3_bucket.tfstate.arn,
      "${aws_s3_bucket.tfstate.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  policy = data.aws_iam_policy_document.tfstate_tls_only.json

  depends_on = [aws_s3_bucket_public_access_block.tfstate]
}

output "state_bucket" {
  description = "Name of the Terraform state bucket; use as `bucket` in every backend.tf."
  value       = aws_s3_bucket.tfstate.id
}

# ---------------------------------------------------------------------------
# CI/CD identity (Bitbucket OIDC) + build-artifacts bucket.
#
# Lives in bootstrap (human-run, LOCAL state) ON PURPOSE:
#   - privilege separation: these are the identities CI assumes, so they must be
#     created by a config CI never applies — CI can't widen its own trust/perms.
#   - they must exist BEFORE the first CI-driven `shared`/`envs` apply (the apply
#     role is what CI assumes to run Terraform).
# Reuses the pre-existing Bitbucket OIDC provider by ARN (create/get is denied).
# ---------------------------------------------------------------------------
module "ci_oidc" {
  source = "../modules/ci-oidc"

  bitbucket_workspace_uuid = var.bitbucket_workspace_uuid
  bitbucket_oidc_issuer    = var.bitbucket_oidc_issuer
  bitbucket_oidc_audience  = var.bitbucket_oidc_audience
  infra_repo_uuid          = var.infra_repo_uuid
  infra_apply_env_uuid     = var.infra_apply_env_uuid
  app_repos                = var.app_repos
}

output "ci_plan_role_arn" {
  description = "ARN of the Bitbucket OIDC infra-plan role (assumed by the plan pipeline)."
  value       = module.ci_oidc.plan_role_arn
}

output "ci_apply_role_arn" {
  description = "ARN of the Bitbucket OIDC infra-apply role (assumed by the apply pipeline)."
  value       = module.ci_oidc.apply_role_arn
}

output "ci_artifacts_bucket" {
  description = "Build-artifacts S3 bucket the deploy pipelines push to."
  value       = module.ci_oidc.artifacts_bucket
}

output "ci_deploy_role_arns" {
  description = "Map of app name -> Bitbucket OIDC deploy role ARN."
  value       = module.ci_oidc.app_deploy_role_arns
}

output "ci_oidc_provider_arn" {
  description = "ARN of the (referenced) Bitbucket OIDC provider."
  value       = module.ci_oidc.oidc_provider_arn
}
