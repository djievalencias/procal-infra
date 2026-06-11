output "public_alb_dns" {
  description = "Public ALB DNS name."
  value       = aws_lb.public.dns_name
}

output "internal_alb_dns" {
  description = "Internal ALB DNS name."
  value       = aws_lb.internal.dns_name
}

output "dora_api_alb_dns" {
  description = "Dedicated dora API ALB DNS name (the api_hostname ALIAS target)."
  value       = aws_lb.dora_api.dns_name
}

output "rds_endpoint" {
  description = "RDS endpoint."
  value       = module.data.db_endpoint
}
