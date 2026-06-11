output "vpc_id" {
  description = "The shared VPC id."
  value       = aws_vpc.this.id
}

output "vpc_cidr" {
  description = "The shared VPC CIDR."
  value       = aws_vpc.this.cidr_block
}

output "public_subnet_ids" {
  description = "Public subnet ids (ALB + NAT)."
  value       = aws_subnet.public[*].id
}

output "private_app_subnet_ids" {
  description = "Private app subnet ids (ASGs + internal ALB + projector Lambda)."
  value       = aws_subnet.private_app[*].id
}

output "private_data_subnet_ids" {
  description = "Private data subnet ids (RDS subnet group)."
  value       = aws_subnet.private_data[*].id
}

output "sg_public_alb_id" {
  value       = aws_security_group.public_alb.id
  description = "Public ALB security group id."
}

output "sg_internal_alb_id" {
  value       = aws_security_group.internal_alb.id
  description = "Internal ALB security group id."
}

output "sg_maps_id" {
  value       = aws_security_group.maps.id
  description = "maps security group id."
}

output "sg_dora_id" {
  value       = aws_security_group.dora.id
  description = "dora security group id."
}

output "sg_dora_alb_id" {
  value       = aws_security_group.dora_alb.id
  description = "Dedicated dora public API ALB security group id."
}

output "sg_backpack_api_id" {
  value       = aws_security_group.backpack_api.id
  description = "backpack-api security group id."
}

output "sg_tico_id" {
  value       = aws_security_group.tico.id
  description = "tico security group id."
}

output "sg_rds_id" {
  value       = aws_security_group.rds.id
  description = "RDS security group id."
}
