output "db_endpoints" {
  value       = { for k, db in aws_db_instance.this : k => db.endpoint }
  description = "RDS connection endpoint (host:port)."
}

output "master_user_secret_arns" {
  value       = { for k, db in aws_db_instance.this : k => try(one(db.master_user_secret).secret_arn, null) }
  description = "RDS-managed master-password secret ARN per db (null when manage_master_user_password=false; creds then live in the service secret)."
}

# Connection fields for the env root to assemble the service secret value.
output "master_usernames" {
  value = { for k, db in aws_db_instance.this : k => db.username }
}

output "master_passwords" {
  value     = { for k, p in random_password.this : k => p.result }
  sensitive = true
}

output "db_hosts" {
  value = { for k, db in aws_db_instance.this : k => db.address }
}

output "db_ports" {
  value = { for k, db in aws_db_instance.this : k => db.port }
}