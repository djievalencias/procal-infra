output "public_alb_dns" {
  description = "Shared public ALB DNS name (group5-procal + group5-procal-api ALIAS target)."
  value       = aws_lb.public.dns_name
}

output "internal_alb_dns" {
  description = "Internal ALB DNS name (private maps -> dora; dora.procal.devopsinstitute.id target)."
  value       = aws_lb.internal.dns_name
}

output "rds_endpoint" {
  description = "RDS endpoint."
  value       = module.data.db_endpoint
}
