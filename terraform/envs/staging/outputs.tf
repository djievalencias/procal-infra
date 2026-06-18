output "rds_endpoint" {
  value       = module.data.db_endpoint
  description = "Staging RDS endpoint"
}