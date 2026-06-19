output "db_endpoints" {
  value       = { for k, db in aws_db_instance.this : k => db.endpoint }
  description = "RDS connection endpoint (host:port)."
}

output "master_user_secret_arns" {
  value       = { for k, db in aws_db_instance.this : k => db.master_user_secret[0].secret_arn }
  description = "ARN of the AWS-managed master-password secret."
}