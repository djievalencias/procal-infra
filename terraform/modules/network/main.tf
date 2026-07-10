# Self-owned VPC for procal: VPC + IGW + single NAT, plus per-env subnets,
# route tables, and security groups. (v2 pivot: this module used to reference a
# shared learner VPC; it now creates its own.)
#
# A dedicated mgmt-public subnet hosts the NAT gateway and the OpenVPN box.

locals {
  name = "group5-procal"
  tags = merge(var.tags, { ManagedBy = "terraform" })

  # Subnets keyed by name. mgmt-public carries shared infra (NAT, OpenVPN).
  subnets = {
    "mgmt-public-3a"     = { cidr = "10.20.0.0/24", az = "ap-southeast-3a", env = "mgmt", tier = "public" }
    "staging-private-3a" = { cidr = "10.20.10.0/24", az = "ap-southeast-3a", env = "staging", tier = "private" }
    "staging-private-3b" = { cidr = "10.20.11.0/24", az = "ap-southeast-3b", env = "staging", tier = "private" }
    "prod-public-3a"     = { cidr = "10.20.20.0/24", az = "ap-southeast-3a", env = "prod", tier = "public" }
    "prod-public-3b"     = { cidr = "10.20.21.0/24", az = "ap-southeast-3b", env = "prod", tier = "public" }
    "prod-private-3a"    = { cidr = "10.20.30.0/24", az = "ap-southeast-3a", env = "prod", tier = "private" }
    "prod-private-3b"    = { cidr = "10.20.31.0/24", az = "ap-southeast-3b", env = "prod", tier = "private" }
  }
}

# VPC + IGW.
resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(local.tags, { Name = "${local.name}-vpc" })
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = merge(local.tags, { Name = "${local.name}-igw" })
}

# Subnets. Public subnets auto-assign a public IP.
resource "aws_subnet" "this" {
  for_each                = local.subnets
  vpc_id                  = aws_vpc.this.id
  cidr_block              = each.value.cidr
  availability_zone       = each.value.az
  map_public_ip_on_launch = each.value.tier == "public"

  tags = merge(local.tags, {
    Name        = "${local.name}-${each.key}"
    Environment = each.value.env
    Tier        = each.value.tier
  })
}

# Single NAT gateway in mgmt-public, shared by all private route tables.
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = merge(local.tags, { Name = "${local.name}-nat-eip" })
}

resource "aws_nat_gateway" "this" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.this["mgmt-public-3a"].id
  tags          = merge(local.tags, { Name = "${local.name}-nat" })
  depends_on    = [aws_internet_gateway.this]
}

# One public route table (IGW) for every public subnet; private RTs egress via NAT.
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  tags   = merge(local.tags, { Name = "${local.name}-public-rt" })
}

resource "aws_route" "public_inet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table" "prod_private" {
  vpc_id = aws_vpc.this.id
  tags   = merge(local.tags, { Name = "${local.name}-prod-private-rt", Environment = "prod" })
}

resource "aws_route" "prod_private_nat" {
  route_table_id         = aws_route_table.prod_private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this.id
}

resource "aws_route_table" "staging_private" {
  vpc_id = aws_vpc.this.id
  tags   = merge(local.tags, { Name = "${local.name}-staging-private-rt", Environment = "staging" })
}

resource "aws_route" "staging_private_nat" {
  route_table_id         = aws_route_table.staging_private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each       = { for k, v in local.subnets : k => v if v.tier == "public" }
  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = aws_route_table.public.id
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

# OpenVPN server: udp/1194 from the internet. Admin is via SSM, so no SSH ingress.
resource "aws_security_group" "openvpn" {
  name        = "${local.name}-openvpn-sg"
  description = "OpenVPN server ingress (udp 1194 from internet)."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-openvpn-sg", Environment = "mgmt" })
}
resource "aws_vpc_security_group_ingress_rule" "openvpn_udp" {
  security_group_id = aws_security_group.openvpn.id
  ip_protocol       = "udp"
  from_port         = 1194
  to_port           = 1194
  cidr_ipv4         = "0.0.0.0/0"
  description       = "OpenVPN udp/1194 from internet"
}
resource "aws_vpc_security_group_egress_rule" "openvpn_all" {
  security_group_id = aws_security_group.openvpn.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# prod public ALB: 80/443 from the internet
resource "aws_security_group" "prod_pubalb" {
  name        = "${local.name}-prod-pubalb-sg"
  description = "prod maps public ALB ingress (internet)."
  vpc_id      = aws_vpc.this.id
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

# prod internal ALB: 443 from maps (the ALB's HTTPS listener; it forwards to
# dora's :8000 target group — that hop is prod_dora_from_internal_alb below).
resource "aws_security_group" "prod_internal_alb" {
  name        = "${local.name}-prod-internal-alb-sg"
  description = "prod internal ALB ingress from maps (private maps to dora)."
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-prod-internal-alb-sg", Environment = "prod" })
}
resource "aws_vpc_security_group_ingress_rule" "prod_internal_alb_from_maps" {
  security_group_id = aws_security_group.prod_internal_alb.id
  ip_protocol       = "tcp"
  # maps reaches dora via DORA_INTERNAL_URL=https://...intalb..., so it connects
  # to the ALB's 443 HTTPS listener — NOT 8000 (that's the ALB->dora target
  # port). The old 8000 rule dropped maps' SYN to :443 → Next.js SSR timeout.
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.prod_maps.id
  description                  = "internal ALB :443 (HTTPS) from maps"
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
  vpc_id      = aws_vpc.this.id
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
  vpc_id      = aws_vpc.this.id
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
  vpc_id      = aws_vpc.this.id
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
  vpc_id      = aws_vpc.this.id
  tags        = merge(local.tags, { Name = "${local.name}-staging-maps-sg", Environment = "staging" })
}
resource "aws_vpc_security_group_ingress_rule" "staging_maps_https" {
  security_group_id = aws_security_group.staging_maps.id
  ip_protocol       = "tcp"
  # nginx on the staging box terminates TLS on 443 — without this, VPN browsers
  # can't reach the site at all (only the raw app port was allowed).
  from_port   = 443
  to_port     = 443
  cidr_ipv4   = var.staging_vpn_cidr
  description = "nginx TLS from VPN"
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
  vpc_id      = aws_vpc.this.id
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
resource "aws_vpc_security_group_ingress_rule" "staging_dora_https" {
  security_group_id = aws_security_group.staging_dora.id
  ip_protocol       = "tcp"
  # nginx TLS for the staging dora API host (same rationale as staging_maps_https).
  from_port   = 443
  to_port     = 443
  cidr_ipv4   = var.staging_vpn_cidr
  description = "nginx TLS from VPN"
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
  vpc_id      = aws_vpc.this.id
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

# sonarqube
resource "aws_security_group" "sonarqube" {
  name        = "${local.name}-sonarqube-sg"
  description = "SonarQube CI server. Inbound 80 and 443 from the VPN only; nginx terminates TLS and proxies to SonarQube on localhost 9000."
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-sonarqube-sg" }
}
resource "aws_vpc_security_group_ingress_rule" "sonarqube_https" {
  security_group_id = aws_security_group.sonarqube.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "HTTPS from the VPN to nginx."
}
resource "aws_vpc_security_group_ingress_rule" "sonarqube_http" {
  security_group_id = aws_security_group.sonarqube.id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "HTTP from the VPN (nginx redirects to HTTPS)."
}

resource "aws_vpc_security_group_ingress_rule" "runner_to_sonarqube" {
  security_group_id            = aws_security_group.sonarqube.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.bitbucket_runner.id
  description                  = "HTTPS from the Bitbucket Runner to SonarQube."
}
resource "aws_vpc_security_group_ingress_rule" "runner_to_sonarqube_direct" {
  security_group_id = aws_security_group.sonarqube.id
  ip_protocol       = "tcp"
  # The sonar-scanner is a Java client: it rejects the self-signed cert on the
  # 443 nginx vhost (curl -k works, the scanner won't). So the runner talks to
  # SonarQube DIRECT on 9000 over plain HTTP — safe box-to-box inside the
  # private VPC. Without this the scanner SYN to :9000 is dropped and the CI
  # step dies with "Connect timed out" getting the server version.
  from_port                    = 9000
  to_port                      = 9000
  referenced_security_group_id = aws_security_group.bitbucket_runner.id
  description                  = "SonarQube 9000 (plain HTTP) from the Bitbucket Runner (scanner)."
}
resource "aws_vpc_security_group_egress_rule" "sonarqube" {
  security_group_id = aws_security_group.sonarqube.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "All egress (package installs, plugin downloads via NAT)."
}

# Grafana
resource "aws_security_group" "grafana" {
  name        = "${local.name}-grafana-sg"
  description = "Grafana server. Inbound 80 and 443 from the VPN only; nginx terminates TLS and proxies to Grafana on localhost 3000."
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-grafana-sg" }
}
resource "aws_vpc_security_group_ingress_rule" "grafana_https" {
  security_group_id = aws_security_group.grafana.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "HTTPS from the VPN to nginx."
}
resource "aws_vpc_security_group_ingress_rule" "grafana_http" {
  security_group_id = aws_security_group.grafana.id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "HTTP from the VPN (nginx redirects to HTTPS)."
}

resource "aws_vpc_security_group_ingress_rule" "grafana_loki_push" {
  security_group_id = aws_security_group.grafana.id
  ip_protocol       = "tcp"
  from_port         = 3100
  to_port           = 3100
  cidr_ipv4         = var.vpc_cidr
  description       = "Loki log push from alloy agents in the VPC."
}

resource "aws_vpc_security_group_ingress_rule" "grafana_mimir_push" {
  security_group_id = aws_security_group.grafana.id
  ip_protocol       = "tcp"
  from_port         = 9009
  to_port           = 9009
  cidr_ipv4         = var.vpc_cidr
  description       = "Mimir metric remote-write from alloy agents in the VPC."
}

resource "aws_vpc_security_group_ingress_rule" "grafana_tempo_otlp_push" {
  security_group_id = aws_security_group.grafana.id
  ip_protocol       = "tcp"
  from_port         = 4318
  to_port           = 4318
  cidr_ipv4         = var.vpc_cidr
  description       = "Tempo OTLP HTTP trace push from alloy agents in the VPC."
}

resource "aws_vpc_security_group_egress_rule" "grafana" {
  security_group_id = aws_security_group.grafana.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "All egress (package installs, plugin downloads via NAT)."
}

resource "aws_security_group" "bitbucket_runner" {
  name        = "${local.name}-bitbucket-runner-sg"
  description = "Bitbucket Runner server. No inbound (SSM-managed); the runner polls Bitbucket outbound and uploads scans to SonarQube."
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-bitbucket-runner-sg" }
}

resource "aws_vpc_security_group_egress_rule" "bitbucket_runner" {
  security_group_id = aws_security_group.bitbucket_runner.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "All egress (package installs, plugin downloads via NAT)."
}

resource "aws_security_group" "gitea_runner" {
  name        = "${local.name}-gitea-runner-sg"
  description = "Gitea Actions runner. No inbound; polls Gitea outbound, pulls images/packages via NAT"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-gitea-runner-sg" }
}

resource "aws_vpc_security_group_egress_rule" "gitea_runner" {
  security_group_id = aws_security_group.gitea_runner.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "All egress (package installs, plugin downloads via NAT)."
}

resource "aws_security_group" "atlantis" {
  name        = "${local.name}-atlantis-sg"
  description = "Atlantis public EC2. Inbound 443 from Bitbucket webhook IPs only; egress all."
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "${local.name}-atlantis-sg" }
}
resource "aws_vpc_security_group_ingress_rule" "atlantis_https" {
  for_each          = toset(var.atlantis_bitbucket_ip_cidrs)
  security_group_id = aws_security_group.atlantis.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = each.value
  description       = "HTTPS from a Bitbucket webhook source range"
}

resource "aws_vpc_security_group_ingress_rule" "atlantis_https_vpn" {
  security_group_id = aws_security_group.atlantis.id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = var.staging_vpn_cidr
  description       = "HTTPS from VPN clients to the Atlantis UI (private-zone name)"
}

resource "aws_vpc_security_group_egress_rule" "atlantis" {
  security_group_id = aws_security_group.atlantis.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "All egress (Bitbucket API, AWS APIs incl. Route53, ACME and Lets Encrypt)."
}
