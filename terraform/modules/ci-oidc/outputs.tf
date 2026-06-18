output "oidc_provider_arn" {
  description = "ARN of the (pre-existing) Bitbucket IAM OIDC provider the roles trust."
  value       = local.bitbucket_provider_arn
}

output "plan_role_arn" {
  description = "ARN of the group5-procal-infra-plan role."
  value       = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  description = "ARN of the group5-procal-infra-apply role."
  value       = aws_iam_role.apply.arn
}

output "artifacts_bucket" {
  description = "Build artifacts S3 bucket name."
  value       = aws_s3_bucket.artifacts.id
}

output "app_deploy_role_arns" {
  description = "Map of app repo name -> deploy role ARN."
  value       = { for k, r in aws_iam_role.app_deploy : k => r.arn }
}
