output "db_endpoint" {
  value       = aws_db_instance.this.endpoint
  description = "RDS connection endpoint (host:port)."
}

output "master_user_secret_arn" {
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
  description = "ARN of the AWS-managed master-password secret."
}