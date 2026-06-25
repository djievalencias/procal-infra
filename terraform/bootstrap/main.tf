# One-time bootstrap, LOCAL state (no backend block; see providers.tf).
# Creates the S3 bucket that backs every other config's backend "s3"
# (S3-native locking via use_lockfile, no DynamoDB table). Apply once by hand
# before anything else.

locals {
  state_bucket = "group5-procal-tfbucket"
}

# Terraform state bucket
module "tfstate_s3" {
  source      = "../modules/s3"
  bucket_name = local.state_bucket
  versioning  = true
  kms         = true
}

moved {
  from = aws_s3_bucket.tfstate
  to   = module.tfstate_s3.aws_s3_bucket.this
}
moved {
  from = aws_s3_bucket_versioning.tfstate
  to   = module.tfstate_s3.aws_s3_bucket_versioning.this
}
moved {
  from = aws_s3_bucket_server_side_encryption_configuration.tfstate
  to   = module.tfstate_s3.aws_s3_bucket_server_side_encryption_configuration.this
}
moved {
  from = aws_s3_bucket_public_access_block.tfstate
  to   = module.tfstate_s3.aws_s3_bucket_public_access_block.this
}
moved {
  from = aws_s3_bucket_policy.tfstate
  to   = module.tfstate_s3.aws_s3_bucket_policy.this
}

output "state_bucket" {
  description = "Name of the Terraform state bucket; use as `bucket` in every backend.tf."
  value       = module.tfstate_s3.bucket_id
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

resource "aws_secretsmanager_secret" "atlantis" {
  name        = "group5-procal-atlantis-secret"
  description = "Atlantis Bitbucket access token + webhook secret (filled out-of-band)."
  tags        = { Name = "group5-procal-atlantis" }
}

output "atlantis_secret_arn" {
  description = "ARN of the Atlantis credentials secret (filled out-of-band)."
  value       = aws_secretsmanager_secret.atlantis.arn
}
