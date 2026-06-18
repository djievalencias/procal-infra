output "secret_arns" {
  value       = { for k, s in aws_secretsmanager_secret.this : k => s.arn }
  description = "Map of service name -> secret ARN."
}

output "read_policy_arns" {
  value       = { for k, s in aws_iam_policy.secret_read : k => s.arn }
  description = "Map of service name -> read policy ARN."
}