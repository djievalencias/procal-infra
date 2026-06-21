# Unit tests for the network module — plan-only, fully mocked AWS provider.
# No real AWS calls / credentials. Run from modules/network/:
#   terraform init -backend=false && terraform test

mock_provider "aws" {}

variables {
  vpc_cidr         = "10.20.0.0/16"
  staging_vpn_cidr = "10.8.0.0/24"
  tags             = { Project = "procal" }
}

# The seven subnets exist with the audited CIDRs/AZs (mgmt-public + per-env).
run "subnets_count_and_cidrs" {
  command = plan

  assert {
    condition     = length(aws_subnet.this) == 7
    error_message = "Expected exactly 7 subnets (mgmt-public, 2 staging-private, 2 prod-public, 2 prod-private)."
  }
  assert {
    condition     = aws_subnet.this["mgmt-public-3a"].cidr_block == "10.20.0.0/24"
    error_message = "mgmt-public-3a CIDR drifted."
  }
  assert {
    condition     = aws_subnet.this["staging-private-3a"].cidr_block == "10.20.10.0/24"
    error_message = "staging-private-3a CIDR drifted."
  }
  assert {
    condition     = aws_subnet.this["prod-private-3b"].cidr_block == "10.20.31.0/24"
    error_message = "prod-private-3b CIDR drifted."
  }
  assert {
    condition     = aws_subnet.this["prod-public-3a"].availability_zone == "ap-southeast-3a"
    error_message = "prod-public-3a AZ drifted."
  }
}

# Private route tables egress via the self-owned NAT; public RT goes to the IGW.
# command = apply: NAT/IGW ids are computed, so equality is only known post-plan
# (mock_provider generates the ids; still no real AWS calls).
run "private_routes_use_nat" {
  command = apply

  assert {
    condition     = aws_route.prod_private_nat.nat_gateway_id == aws_nat_gateway.this.id
    error_message = "Prod private default route must point at the NAT gateway."
  }
  assert {
    condition     = aws_route.staging_private_nat.nat_gateway_id == aws_nat_gateway.this.id
    error_message = "Staging private default route must point at the NAT gateway."
  }
  assert {
    condition     = aws_route.public_inet.gateway_id == aws_internet_gateway.this.id
    error_message = "Public route must default-route to the IGW."
  }
}

# The NAT lives in mgmt-public and OpenVPN is udp/1194 from the internet.
run "mgmt_nat_and_openvpn" {
  command = apply

  assert {
    condition     = aws_nat_gateway.this.subnet_id == aws_subnet.this["mgmt-public-3a"].id
    error_message = "NAT gateway must sit in the mgmt-public subnet."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.openvpn_udp.from_port == 1194 && aws_vpc_security_group_ingress_rule.openvpn_udp.ip_protocol == "udp"
    error_message = "OpenVPN must expose udp/1194."
  }
  assert {
    condition     = aws_vpc_security_group_ingress_rule.openvpn_udp.cidr_ipv4 == "0.0.0.0/0"
    error_message = "OpenVPN udp/1194 must be reachable from the internet."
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
