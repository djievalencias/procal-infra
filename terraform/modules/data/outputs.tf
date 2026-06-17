output "db_instance_id" {
  description = "RDS instance id."
  value       = aws_db_instance.this.id
}

output "db_endpoint" {
  description = "RDS connection endpoint (host:port)."
  value       = aws_db_instance.this.endpoint
}

output "db_address" {
  description = "RDS hostname (for the db.procal.internal private-zone record)."
  value       = aws_db_instance.this.address
}

output "db_subnet_group_name" {
  description = "DB subnet group name."
  value       = aws_db_subnet_group.this.name
}

output "master_user_secret_arn" {
  description = "ARN of the RDS-managed master-credentials secret (read by the post-apply bootstrap)."
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}
