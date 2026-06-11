# modules/network — ONE shared VPC (dev + prod), 2 AZs, ONE shared NAT.
#
# Three tiers per AZ: public, private-app, private-data.
# Public -> IGW; private-app -> single shared NAT; private-data -> no internet.
# Plus an S3 gateway VPC endpoint and the per-tier security groups.

locals {
  name = "group5-procal"
  tags = merge(var.tags, { Project = "procal", ManagedBy = "terraform" })
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # required for the private hosted zone

  tags = merge(local.tags, { Name = "${local.name}-vpc" })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = merge(local.tags, { Name = "${local.name}-igw" })
}

# ---------------------------------------------------------------------------
# Subnets
# ---------------------------------------------------------------------------
resource "aws_subnet" "public" {
  count                   = length(var.public_subnet_cidrs)
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.public_subnet_cidrs[count.index]
  availability_zone       = var.azs[count.index]
  map_public_ip_on_launch = true

  tags = merge(local.tags, {
    Name = "${local.name}-public-${count.index}"
    Tier = "public"
  })
}

resource "aws_subnet" "private_app" {
  count             = length(var.private_app_subnet_cidrs)
  vpc_id            = aws_vpc.this.id
  cidr_block        = var.private_app_subnet_cidrs[count.index]
  availability_zone = var.azs[count.index]

  tags = merge(local.tags, {
    Name = "${local.name}-app-${count.index}"
    Tier = "private-app"
  })
}

resource "aws_subnet" "private_data" {
  count             = length(var.private_data_subnet_cidrs)
  vpc_id            = aws_vpc.this.id
  cidr_block        = var.private_data_subnet_cidrs[count.index]
  availability_zone = var.azs[count.index]

  tags = merge(local.tags, {
    Name = "${local.name}-data-${count.index}"
    Tier = "private-data"
  })
}

# ---------------------------------------------------------------------------
# ONE shared NAT gateway (the dominant fixed cost; single, shared dev+prod).
# Lives in the first public subnet.
# ---------------------------------------------------------------------------
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = merge(local.tags, { Name = "${local.name}-nat-eip" })

  depends_on = [aws_internet_gateway.this]
}

resource "aws_nat_gateway" "this" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id
  tags          = merge(local.tags, { Name = "${local.name}-nat" })

  depends_on = [aws_internet_gateway.this]
}

# ---------------------------------------------------------------------------
# Route tables
# ---------------------------------------------------------------------------
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  tags   = merge(local.tags, { Name = "${local.name}-rt-public" })
}

resource "aws_route" "public_inet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  count          = length(aws_subnet.public)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# Private app subnets share one route table -> single NAT.
resource "aws_route_table" "private_app" {
  vpc_id = aws_vpc.this.id
  tags   = merge(local.tags, { Name = "${local.name}-rt-app" })
}

resource "aws_route" "private_app_nat" {
  route_table_id         = aws_route_table.private_app.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this.id
}

resource "aws_route_table_association" "private_app" {
  count          = length(aws_subnet.private_app)
  subnet_id      = aws_subnet.private_app[count.index].id
  route_table_id = aws_route_table.private_app.id
}

# Private data subnets: no internet route at all.
resource "aws_route_table" "private_data" {
  vpc_id = aws_vpc.this.id
  tags   = merge(local.tags, { Name = "${local.name}-rt-data" })
}

resource "aws_route_table_association" "private_data" {
  count          = length(aws_subnet.private_data)
  subnet_id      = aws_subnet.private_data[count.index].id
  route_table_id = aws_route_table.private_data.id
}

# ---------------------------------------------------------------------------
# S3 gateway VPC endpoint (free; keeps artifact/document/state traffic off NAT).
# ---------------------------------------------------------------------------
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.ap-southeast-3.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.private_app.id,
    aws_route_table.private_data.id,
  ]

  tags = merge(local.tags, { Name = "${local.name}-vpce-s3" })
}

# ---------------------------------------------------------------------------
# Security groups — least privilege, reference each other (not CIDRs).
# ---------------------------------------------------------------------------

# Public ALB: 80/443 from the internet.
resource "aws_security_group" "public_alb" {
  name        = "${local.name}-sg-public-alb"
  description = "Public ALB ingress (internet)."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-sg-public-alb" })
}

resource "aws_vpc_security_group_ingress_rule" "public_alb_https" {
  security_group_id = aws_security_group.public_alb.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
  description       = "HTTPS from internet"
}

resource "aws_vpc_security_group_ingress_rule" "public_alb_http" {
  security_group_id = aws_security_group.public_alb.id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
  description       = "HTTP from internet (redirect to 443)"
}

resource "aws_vpc_security_group_egress_rule" "public_alb_all" {
  security_group_id = aws_security_group.public_alb.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# maps: :5173 from the public ALB only.
resource "aws_security_group" "maps" {
  name        = "${local.name}-sg-maps"
  description = "maps ASG ingress from public ALB."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-sg-maps" })
}

resource "aws_vpc_security_group_ingress_rule" "maps_from_public_alb" {
  security_group_id            = aws_security_group.maps.id
  ip_protocol                  = "tcp"
  from_port                    = 5173
  to_port                      = 5173
  referenced_security_group_id = aws_security_group.public_alb.id
  description                  = "maps :5173 from public ALB"
}

resource "aws_vpc_security_group_egress_rule" "maps_all" {
  security_group_id = aws_security_group.maps.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# Internal ALB: :8000 from maps and from tico (tico -> dora goes via internal ALB).
resource "aws_security_group" "internal_alb" {
  name        = "${local.name}-sg-internal-alb"
  description = "Internal ALB ingress from maps and tico."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-sg-internal-alb" })
}

resource "aws_vpc_security_group_ingress_rule" "internal_alb_from_maps" {
  security_group_id            = aws_security_group.internal_alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.maps.id
  description                  = "internal ALB :8000 from maps"
}

resource "aws_vpc_security_group_ingress_rule" "internal_alb_from_tico" {
  security_group_id            = aws_security_group.internal_alb.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.tico.id
  description                  = "internal ALB :8000 from tico (tico->dora)"
}

resource "aws_vpc_security_group_egress_rule" "internal_alb_all" {
  security_group_id = aws_security_group.internal_alb.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# dora / backpack-api / tico: :8000 from the internal ALB only.
resource "aws_security_group" "dora" {
  name        = "${local.name}-sg-dora"
  description = "dora ASG ingress from internal ALB."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-sg-dora" })
}

resource "aws_vpc_security_group_ingress_rule" "dora_from_internal_alb" {
  security_group_id            = aws_security_group.dora.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.internal_alb.id
  description                  = "dora :8000 from internal ALB"
}

# Dedicated PUBLIC ALB for dora's direct API (diego iOS app) — its own
# internet-facing front door, separate from the maps public ALB. 80/443 from
# the internet. Shared across envs (single VPC), so defined exactly once here.
resource "aws_security_group" "dora_alb" {
  name        = "${local.name}-sg-dora-alb"
  description = "Dedicated dora public API ALB ingress (internet)."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-sg-dora-alb" })
}

resource "aws_vpc_security_group_ingress_rule" "dora_alb_https" {
  security_group_id = aws_security_group.dora_alb.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
  description       = "HTTPS from internet"
}

resource "aws_vpc_security_group_ingress_rule" "dora_alb_http" {
  security_group_id = aws_security_group.dora_alb.id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
  description       = "HTTP from internet (redirect to 443)"
}

resource "aws_vpc_security_group_egress_rule" "dora_alb_all" {
  security_group_id = aws_security_group.dora_alb.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# dora accepts :8000 from its dedicated public ALB (api.<zone> / api-dev.<zone>,
# diego iOS direct API). SGs are shared across envs (single VPC), defined once.
resource "aws_vpc_security_group_ingress_rule" "dora_from_dora_alb" {
  security_group_id            = aws_security_group.dora.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.dora_alb.id
  description                  = "dora :8000 from dedicated dora public ALB (diego iOS direct API)"
}

resource "aws_vpc_security_group_egress_rule" "dora_all" {
  security_group_id = aws_security_group.dora.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_security_group" "backpack_api" {
  name        = "${local.name}-sg-backpack-api"
  description = "backpack-api ASG ingress from internal ALB."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-sg-backpack-api" })
}

resource "aws_vpc_security_group_ingress_rule" "backpack_from_internal_alb" {
  security_group_id            = aws_security_group.backpack_api.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.internal_alb.id
  description                  = "backpack-api :8000 from internal ALB"
}

resource "aws_vpc_security_group_egress_rule" "backpack_all" {
  security_group_id = aws_security_group.backpack_api.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_security_group" "tico" {
  name        = "${local.name}-sg-tico"
  description = "tico ASG ingress from internal ALB."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-sg-tico" })
}

resource "aws_vpc_security_group_ingress_rule" "tico_from_internal_alb" {
  security_group_id            = aws_security_group.tico.id
  ip_protocol                  = "tcp"
  from_port                    = 8000
  to_port                      = 8000
  referenced_security_group_id = aws_security_group.internal_alb.id
  description                  = "tico :8000 from internal ALB"
}

resource "aws_vpc_security_group_egress_rule" "tico_all" {
  security_group_id = aws_security_group.tico.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# RDS: :5432 from dora, backpack-api, and the projector Lambda SG.
resource "aws_security_group" "rds" {
  name        = "${local.name}-sg-rds"
  description = "RDS ingress from dora, backpack-api, projector Lambda."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-sg-rds" })
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_dora" {
  security_group_id            = aws_security_group.rds.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.dora.id
  description                  = "Postgres from dora"
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_backpack" {
  security_group_id            = aws_security_group.rds.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.backpack_api.id
  description                  = "Postgres from backpack-api"
}

resource "aws_vpc_security_group_egress_rule" "rds_all" {
  security_group_id = aws_security_group.rds.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
