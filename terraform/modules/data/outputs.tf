output "db_endpoints" {
  value       = { for k, db in aws_db_instance.this : k => db.endpoint }
  description = "RDS connection endpoint (host:port)."
}

output "master_user_secret_arns" {
  value = merge(
    { for k, db in aws_db_instance.this : k => try(one(db.master_user_secret).secret_arn, null) },
    { for k, s in aws_secretsmanager_secret.rds : k => s.arn },
  )
  description = "Per-db master-credentials secret ARN — the RDS-managed secret when manage_master_user_password=true, else the module's own secret."
}