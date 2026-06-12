output "maps_private_ip" {
  description = "Private IP of the staging maps box; the private-zone A-record target."
  value       = aws_instance.maps.private_ip
}

output "dora_private_ip" {
  description = "Private IP of the staging dora box; the private-zone A-record target."
  value       = aws_instance.dora.private_ip
}

output "rds_endpoint" {
  description = "RDS endpoint."
  value       = module.data.db_endpoint
}
