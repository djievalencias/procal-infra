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

  # The in-VPC Gitea Actions runner (shared/'s iam_gitea_runner role). NOTE:
  # this trust is currently INERT — LearnerRoleBoundary-Ch1 allows no sts:*, so
  # the boundaried runner role can never exercise it; its deploy lanes carry
  # the permissions directly instead (shared/iam.tf gitea_runner_deploy).
  # Kept because (a) removing it needs iam:UpdateAssumeRolePolicy (denied to
  # every identity we hold; these roles were REPLACED to add it), and (b) it
  # becomes live automatically if the mentor ever loosens the boundary. The
  # role is created by shared/; IAM validates AWS principals at policy-write
  # time, so on a from-scratch account apply shared before bootstrap here.
  runner_trust_role_arns = ["arn:aws:iam::092201262369:role/group5-procal-gitea-runner-role"]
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

module "atlantis_secret" {
  source      = "../modules/secrets"
  name_prefix = var.name_prefix
  secrets     = var.atlantis_secrets
}