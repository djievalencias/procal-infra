output "rds_endpoint" {
  value       = module.data.db_endpoints["rds"]
  description = "Production RDS endpoint"
}