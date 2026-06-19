# Per-env subnets, route tables, and security groups in the shared VPC.
# The VPC, IGW, and NAT are referenced (data sources), not created here.

locals {
  name = "group5-procal"
  tags = merge(var.tags, { Project = "procal", ManagedBy = "terraform" })

  # Subnets keyed by name.
  subnets = {
    "staging-private-3a" = { cidr = "172.31.157.0/26", az = "ap-southeast-3a", env = "staging", tier = "private" }
    "staging-private-3b" = { cidr = "172.31.157.64/26", az = "ap-southeast-3b", env = "staging", tier = "private" }
    "prod-public-3a"     = { cidr = "172.31.156.0/26", az = "ap-southeast-3a", env = "prod", tier = "public" }
    "prod-public-3b"     = { cidr = "172.31.156.64/26", az = "ap-southeast-3b", env = "prod", tier = "public" }
    "prod-private-3a"    = { cidr = "172.31.156.128/26", az = "ap-southeast-3a", env = "prod", tier = "private" }
    "prod-private-3b"    = { cidr = "172.31.156.192/26", az = "ap-southeast-3b", env = "prod", tier = "private" }
  }
}

# Shared VPC and IGW: referenced, not created.
data "aws_vpc" "shared" {
  id = var.vpc_id
}

data "aws_internet_gateway" "shared" {
  filter {
    name   = "attachment.vpc-id"
    values = [var.vpc_id]
  }
}

# Subnets.
resource "aws_subnet" "this" {
  for_each          = local.subnets
  vpc_id            = data.aws_vpc.shared.id
  cidr_block        = each.value.cidr
  availability_zone = each.value.az

  tags = merge(local.tags, {
    Name        = "${local.name}-${each.key}"
    Environment = each.value.env
    Tier        = each.value.tier
  })
}

# Route tables: prod-public to the IGW, private subnets to the NAT.
resource "aws_route_table" "prod_public" {
  vpc_id = data.aws_vpc.shared.id
  tags   = merge(local.tags, { Name = "${local.name}-prod-public-rt", Environment = "prod" })
}

resource "aws_route" "prod_public_inet" {
  route_table_id         = aws_route_table.prod_public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = data.aws_internet_gateway.shared.id
}

resource "aws_route_table" "prod_private" {
  vpc_id = data.aws_vpc.shared.id
  tags   = merge(local.tags, { Name = "${local.name}-prod-private-rt", Environment = "prod" })
}

resource "aws_route" "prod_private_nat" {
  route_table_id         = aws_route_table.prod_private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = var.nat_gateway_id
}

resource "aws_route_table" "staging_private" {
  vpc_id = data.aws_vpc.shared.id
  tags   = merge(local.tags, { Name = "${local.name}-staging-private-rt", Environment = "staging" })
}

resource "aws_route" "staging_private_nat" {
  route_table_id         = aws_route_table.staging_private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = var.nat_gateway_id
}

resource "aws_route_table_association" "prod_public" {
  for_each       = { for k, v in local.subnets : k => v if v.env == "prod" && v.tier == "public" }
  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = aws_route_table.prod_public.id
}

resource "aws_route_table_association" "prod_private" {
  for_each       = { for k, v in local.subnets : k => v if v.env == "prod" && v.tier == "private" }
  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = aws_route_table.prod_private.id
}

resource "aws_route_table_association" "staging_private" {
  for_each       = { for k, v in local.subnets : k => v if v.env == "staging" }
  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = aws_route_table.staging_private.id
}

# Security groups. Egress open; ingress references peer SGs where possible.
# Staging is VPN only; prod sits behind ALBs.

# prod public ALB: 80/443 from the internet
resource "aws_security_group" "prod_pubalb" {
  name        = "${local.name}-prod-pubalb-sg"
  description = "prod maps public ALB ingress (internet)."
  vpc_id      = data.aws_vpc.shared.id
  tags        = merge(local.tags, { Name = "${local.name}-prod-pubalb-sg", Environment = "prod" })
}
resource "aws_vpc_security_group_ingress_rule" "prod_pubalb_https" {
  security_group_id = aws_security_group.prod_pubalb.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
  description       = "HTTPS from internet"
}
resource "aws_vpc_security_group_ingress_rule" "prod_pubalb_http" {
  security_group_id = aws_security_group.prod_pubalb.id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
  description       = "HTTP from internet (redirect to 443)"
}
resource "aws_vpc_security_group_egress_rule" "prod_pubalb_all" {
  security_group_id = aws_security_group.prod_pubalb.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# prod internal ALB: 8000 from maps
resource "aws_security_group" "prod_internal_alb" {
  name        = "${local.name}-prod-internal-alb-sg"
  description = "prod internal ALB ingress from maps (private maps to dora)."
  vpc_id      = data.aws_vpc.shared.id
  tags        = merge(local.tags, { Name = "${local.name}-prod-internal-alb-sg", Environment = "prod" })
}
resource "aws_vpc_security_group_ingress_rule" "prod_internal_alb_from_maps" {
  security_group_id            = aws_security_group.prod_internal_alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.prod_maps.id
  description                  = "internal ALB :8000 from maps"
}
resource "aws_vpc_security_group_egress_rule" "prod_internal_alb_all" {
  security_group_id = aws_security_group.prod_internal_alb.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# prod maps: 5173 from public ALB, SSH from VPN
resource "aws_security_group" "prod_maps" {
  name        = "${local.name}-prod-maps-sg"
  description = "prod maps ingress from the public ALB."
  vpc_id      = data.aws_vpc.shared.id
  tags        = merge(local.tags, { Name = "${local.name}-prod-maps-sg", Environment = "prod" })
}
resource "aws_vpc_security_group_ingress_rule" "prod_maps_from_pubalb" {
  security_group_id            = aws_security_group.prod_maps.id
  ip_protocol                  = "tcp"
  from_port                    = 5173
  to_port                      = 5173
  referenced_security_group_id = aws_security_group.prod_pubalb.id
  description                  = "maps :5173 from public ALB"
}
resource "aws_vpc_security_group_ingress_rule" "prod_maps_ssh" {
  security_group_id = aws_security_group.prod_maps.id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "SSH from VPN"
}
resource "aws_vpc_security_group_egress_rule" "prod_maps_all" {
  security_group_id = aws_security_group.prod_maps.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# prod dora: 8000 from maps and public ALB, SSH from VPN
resource "aws_security_group" "prod_dora" {
  name        = "${local.name}-prod-dora-sg"
  description = "prod dora ingress from maps and dora public ALB."
  vpc_id      = data.aws_vpc.shared.id
  tags        = merge(local.tags, { Name = "${local.name}-prod-dora-sg", Environment = "prod" })
}
resource "aws_vpc_security_group_ingress_rule" "prod_dora_from_internal_alb" {
  security_group_id            = aws_security_group.prod_dora.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.prod_internal_alb.id
  description                  = "dora :8000 from internal ALB (maps path)"
}
resource "aws_vpc_security_group_ingress_rule" "prod_dora_from_pubalb" {
  security_group_id            = aws_security_group.prod_dora.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.prod_pubalb.id
  description                  = "dora :8000 from shared public ALB (diego via host rule)"
}
resource "aws_vpc_security_group_ingress_rule" "prod_dora_ssh" {
  security_group_id = aws_security_group.prod_dora.id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "SSH from VPN"
}
resource "aws_vpc_security_group_egress_rule" "prod_dora_all" {
  security_group_id = aws_security_group.prod_dora.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# prod RDS: 5432 from dora
resource "aws_security_group" "prod_rds" {
  name        = "${local.name}-prod-rds-sg"
  description = "prod RDS ingress from dora."
  vpc_id      = data.aws_vpc.shared.id
  tags        = merge(local.tags, { Name = "${local.name}-prod-rds-sg", Environment = "prod" })
}
resource "aws_vpc_security_group_ingress_rule" "prod_rds_from_dora" {
  security_group_id            = aws_security_group.prod_rds.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.prod_dora.id
  description                  = "Postgres from dora"
}
resource "aws_vpc_security_group_egress_rule" "prod_rds_all" {
  security_group_id = aws_security_group.prod_rds.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# staging maps: 5173 and SSH, VPN only
resource "aws_security_group" "staging_maps" {
  name        = "${local.name}-staging-maps-sg"
  description = "staging maps ingress from the VPN."
  vpc_id      = data.aws_vpc.shared.id
  tags        = merge(local.tags, { Name = "${local.name}-staging-maps-sg", Environment = "staging" })
}
resource "aws_vpc_security_group_ingress_rule" "staging_maps_app" {
  security_group_id = aws_security_group.staging_maps.id
  ip_protocol       = "tcp"
  from_port         = 5173
  to_port           = 5173
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "maps :5173 from VPN"
}
resource "aws_vpc_security_group_ingress_rule" "staging_maps_ssh" {
  security_group_id = aws_security_group.staging_maps.id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "SSH from VPN"
}
resource "aws_vpc_security_group_egress_rule" "staging_maps_all" {
  security_group_id = aws_security_group.staging_maps.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# staging dora: 8000 from maps and VPN, SSH from VPN
resource "aws_security_group" "staging_dora" {
  name        = "${local.name}-staging-dora-sg"
  description = "staging dora ingress from maps and the VPN."
  vpc_id      = data.aws_vpc.shared.id
  tags        = merge(local.tags, { Name = "${local.name}-staging-dora-sg", Environment = "staging" })
}
resource "aws_vpc_security_group_ingress_rule" "staging_dora_from_maps" {
  security_group_id            = aws_security_group.staging_dora.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.staging_maps.id
  description                  = "dora :8000 from maps"
}
resource "aws_vpc_security_group_ingress_rule" "staging_dora_from_vpn" {
  security_group_id = aws_security_group.staging_dora.id
  ip_protocol       = "tcp"
  from_port         = 8000
  to_port           = 8000
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "dora :8000 from VPN (diego/developer testing)"
}
resource "aws_vpc_security_group_ingress_rule" "staging_dora_ssh" {
  security_group_id = aws_security_group.staging_dora.id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "SSH from VPN"
}
resource "aws_vpc_security_group_egress_rule" "staging_dora_all" {
  security_group_id = aws_security_group.staging_dora.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# staging RDS: 5432 from dora
resource "aws_security_group" "staging_rds" {
  name        = "${local.name}-staging-rds-sg"
  description = "staging RDS ingress from dora."
  vpc_id      = data.aws_vpc.shared.id
  tags        = merge(local.tags, { Name = "${local.name}-staging-rds-sg", Environment = "staging" })
}
resource "aws_vpc_security_group_ingress_rule" "staging_rds_from_dora" {
  security_group_id            = aws_security_group.staging_rds.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.staging_dora.id
  description                  = "Postgres from dora"
}
resource "aws_vpc_security_group_egress_rule" "staging_rds_all" {
  security_group_id = aws_security_group.staging_rds.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
