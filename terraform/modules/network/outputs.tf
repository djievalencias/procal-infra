# Exported for the shared root and (via terraform_remote_state) the env roots.

output "vpc_id" {
  value       = data.aws_vpc.shared.id
  description = "Shared VPC id."
}

output "vpc_cidr" {
  value       = data.aws_vpc.shared.cidr_block
  description = "Shared VPC CIDR."
}

output "staging_private_subnet_ids" {
  value       = [for k, s in aws_subnet.this : s.id if startswith(k, "staging-private")]
  description = "Staging private subnet ids (3a, 3b)."
}

output "prod_public_subnet_ids" {
  value       = [for k, s in aws_subnet.this : s.id if startswith(k, "prod-public")]
  description = "Prod public subnet ids (ALBs)."
}

output "prod_private_subnet_ids" {
  value       = [for k, s in aws_subnet.this : s.id if startswith(k, "prod-private")]
  description = "Prod private subnet ids (ASG instances, RDS)."
}

output "sg_prod_pubalb_id" {
  value = aws_security_group.prod_pubalb.id
}

output "sg_prod_internal_alb_id" {
  value = aws_security_group.prod_internal_alb.id
}

output "sg_prod_maps_id" {
  value = aws_security_group.prod_maps.id
}

output "sg_prod_dora_id" {
  value = aws_security_group.prod_dora.id
}

output "sg_prod_rds_id" {
  value = aws_security_group.prod_rds.id
}

output "sg_staging_maps_id" {
  value = aws_security_group.staging_maps.id
}

output "sg_staging_dora_id" {
  value = aws_security_group.staging_dora.id
}

output "sg_staging_rds_id" {
  value = aws_security_group.staging_rds.id
}
