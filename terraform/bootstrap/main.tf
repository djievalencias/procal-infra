# One-time bootstrap, LOCAL state (no backend block; see providers.tf).
# Creates the S3 bucket that backs every other config's backend "s3"
# (S3-native locking via use_lockfile, no DynamoDB table). Apply once by hand
# before anything else.

locals {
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

# CI/CD identity (Bitbucket OIDC) + build-artifacts bucket. Kept in bootstrap so
# CI can't manage the identity it assumes, and so the roles exist before the first
# CI-driven apply. Reuses the existing OIDC provider by ARN.
module "ci_oidc" {
  source = "../modules/ci-oidc"

  bitbucket_workspace_uuid = var.bitbucket_workspace_uuid
  bitbucket_oidc_issuer    = var.bitbucket_oidc_issuer
  bitbucket_oidc_audience  = var.bitbucket_oidc_audience
  app_repos                = var.app_repos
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
