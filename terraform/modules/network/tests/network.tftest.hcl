# Unit tests for the network module — plan-only, fully mocked AWS provider.
# No real AWS calls / credentials. Run from modules/network/:
#   terraform init -backend=false && terraform test

mock_provider "aws" {}

variables {
  vpc_id           = "vpc-test000000000000"
  nat_gateway_id   = "nat-test000000000000"
  staging_vpn_cidr = "10.0.0.42/32"
  tags             = { Project = "procal" }
}

# The six per-env subnets exist with the audited CIDRs/AZs.
run "subnets_count_and_cidrs" {
  command = plan

  assert {
    condition     = length(aws_subnet.this) == 6
    error_message = "Expected exactly 6 subnets (2 staging-private, 2 prod-public, 2 prod-private)."
  }
  assert {
    condition     = aws_subnet.this["staging-private-3a"].cidr_block == "172.31.157.0/26"
    error_message = "staging-private-3a CIDR drifted."
  }
  assert {
    condition     = aws_subnet.this["prod-private-3b"].cidr_block == "172.31.156.192/26"
    error_message = "prod-private-3b CIDR drifted."
  }
  assert {
    condition     = aws_subnet.this["prod-public-3a"].availability_zone == "ap-southeast-3a"
    error_message = "prod-public-3a AZ drifted."
  }
}

# Private route tables egress via the shared NAT (referenced, not created).
run "private_routes_use_shared_nat" {
  command = plan

  assert {
    condition     = aws_route.prod_private_nat.nat_gateway_id == var.nat_gateway_id
    error_message = "Prod private default route must point at the shared NAT gateway."
  }
  assert {
    condition     = aws_route.staging_private_nat.nat_gateway_id == var.nat_gateway_id
    error_message = "Staging private default route must point at the shared NAT gateway."
  }
  assert {
    condition     = aws_route.prod_public_inet.destination_cidr_block == "0.0.0.0/0"
    error_message = "Prod public route must default-route to the IGW."
  }
}

# The public ALB is the only SG open to the internet, and only on 80/443.
run "public_alb_open_only_on_web_ports" {
  command = plan

  assert {
    condition     = aws_vpc_security_group_ingress_rule.prod_pubalb_https.cidr_ipv4 == "0.0.0.0/0"
    error_message = "Public ALB HTTPS must be open to the internet."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.prod_pubalb_https.from_port == 443 && aws_vpc_security_group_ingress_rule.prod_pubalb_https.to_port == 443
    error_message = "Public ALB HTTPS rule must be exactly 443."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.prod_pubalb_http.from_port == 80 && aws_vpc_security_group_ingress_rule.prod_pubalb_http.to_port == 80
    error_message = "Public ALB HTTP rule must be exactly 80."
  }
}

# Databases only ever accept Postgres from their dora SG (not from the internet).
run "rds_only_postgres" {
  command = plan

  assert {
    condition     = aws_vpc_security_group_ingress_rule.prod_rds_from_dora.from_port == 5432 && aws_vpc_security_group_ingress_rule.prod_rds_from_dora.to_port == 5432
    error_message = "Prod RDS must only allow Postgres 5432."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.staging_rds_from_dora.from_port == 5432
    error_message = "Staging RDS must allow Postgres 5432."
  }
}

# Staging + all SSH is VPN-locked to the VPN CIDR, never 0.0.0.0/0.
run "staging_and_ssh_are_vpn_locked" {
  command = plan

  assert {
    condition     = aws_vpc_security_group_ingress_rule.staging_maps_app.cidr_ipv4 == var.staging_vpn_cidr
    error_message = "Staging maps :5173 must be VPN-locked."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.staging_dora_from_vpn.cidr_ipv4 == var.staging_vpn_cidr
    error_message = "Staging dora :8000-from-VPN must use the VPN CIDR variable."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.prod_maps_ssh.cidr_ipv4 == var.staging_vpn_cidr
    error_message = "Prod maps SSH must be VPN-locked, not open to the internet."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.prod_dora_ssh.cidr_ipv4 == var.staging_vpn_cidr
    error_message = "Prod dora SSH must be VPN-locked, not open to the internet."
  }
}
