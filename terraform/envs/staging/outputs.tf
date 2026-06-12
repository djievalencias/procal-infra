output "dev_instance_private_ip" {
  description = "Private IP of the single dev box (dora + maps); the Route 53 A-record target."
  value       = aws_instance.dev.private_ip
}

output "rds_endpoint" {
  description = "RDS endpoint."
  value       = module.data.db_endpoint
}
