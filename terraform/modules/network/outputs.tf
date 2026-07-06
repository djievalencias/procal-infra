# Exported for the shared root and (via terraform_remote_state) the env roots.

output "vpc_id" {
  value       = aws_vpc.this.id
  description = "Procal VPC id."
}

output "vpc_cidr" {
  value       = aws_vpc.this.cidr_block
  description = "Procal VPC CIDR."
}

output "nat_gateway_id" {
  value       = aws_nat_gateway.this.id
  description = "Single NAT gateway id (private subnets' default route)."
}

output "mgmt_public_subnet_id" {
  value       = aws_subnet.this["mgmt-public-3a"].id
  description = "Public subnet hosting the NAT gateway and OpenVPN box."
}

output "sg_openvpn_id" {
  value       = aws_security_group.openvpn.id
  description = "OpenVPN server security group id."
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

output "sg_sonarqube_id" {
  value = aws_security_group.sonarqube.id
}

output "sg_grafana_id" {
  value = aws_security_group.grafana.id
}

output "sg_bitbucket_runner_id" {
  value = aws_security_group.bitbucket_runner.id
}

output "sg_atlantis_id" {
  value = aws_security_group.atlantis.id
}
# Private route tables — exposed so shared/vpn.tf can add the VPN-client
# return routes (10.8.0.0/24 -> the OpenVPN box's ENI). Contract: add-only.
output "staging_private_route_table_id" {
  value = aws_route_table.staging_private.id
}

output "prod_private_route_table_id" {
  value = aws_route_table.prod_private.id
}
