output "secret_arn" {
  value       = aws_secretsmanager_secret.dora.arn
  description = "The ARN of dora's RDS credentials secret."
}

output "read_policy_arn" {
  value       = aws_iam_policy.dora_secret_read.arn
  description = "The ARN of the IAM policy granting read access to dora's secrets."
}