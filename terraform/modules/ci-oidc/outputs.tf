output "oidc_provider_arn" {
  description = "ARN of the (pre-existing) Bitbucket IAM OIDC provider the roles trust."
  value       = local.bitbucket_provider_arn
}

output "artifacts_bucket" {
  description = "Build artifacts S3 bucket name."
  value       = module.artifacts_s3.bucket_name
}

output "app_deploy_role_arns" {
  description = "Map of app repo name -> deploy role ARN."
  value       = { for k, r in aws_iam_role.app_deploy : k => r.arn }
}
