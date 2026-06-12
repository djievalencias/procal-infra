# envs/dev — composition for the dev environment.
#
# Dev has NO load balancers and NO ASGs. It is a SINGLE private EC2 instance
# running both dora (:8000) and maps (:5173), reached over a VPN into the VPC.
# Route 53 points straight at the instance's private IP and clients hit it
# directly over HTTP. RDS (single-AZ) is the only other piece.

data "terraform_remote_state" "shared" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "procal/shared/terraform.tfstate"
    region = "ap-southeast-3"
  }
}

locals {
  s    = data.terraform_remote_state.shared.outputs
  env  = var.env
  tags = { Project = "procal", Environment = var.env, ManagedBy = "terraform" }

  # dev folds onto a single app subnet.
  app_subnets = slice(local.s.private_app_subnet_ids, 0, var.app_subnet_count)
}

# ---------------------------------------------------------------------------
# RDS (single-AZ in dev).
# ---------------------------------------------------------------------------
module "data" {
  source             = "../../modules/data"
  env                = local.env
  subnet_ids         = local.s.private_data_subnet_ids
  security_group_ids = [local.s.sg_rds_id]
  instance_class     = var.rds_instance_class
  multi_az           = var.rds_multi_az
  allocated_storage  = var.rds_allocated_storage
  master_password    = var.rds_master_password
  tags               = local.tags
}

# ---------------------------------------------------------------------------
# Single dev box — runs dora (:8000) + maps (:5173). Private; reached over the
# VPN into the VPC (so no public IP, no ALB). Its SG accepts those ports + SSH
# only from within the VPC (where VPN clients land).
# ---------------------------------------------------------------------------
resource "aws_security_group" "dev" {
  name        = "group5-procal-dev-box-sg"
  description = "Dev box: dora/maps/ssh from within the VPC (VPN clients)."
  vpc_id      = local.s.vpc_id
  tags        = merge(local.tags, { Name = "group5-procal-dev-box-sg" })
}

resource "aws_vpc_security_group_ingress_rule" "dev_dora" {
  security_group_id = aws_security_group.dev.id
  ip_protocol       = "tcp"
  from_port         = 8000
  to_port           = 8000
  cidr_ipv4         = local.s.vpc_cidr
  description       = "dora :8000 from within the VPC (VPN)"
}

resource "aws_vpc_security_group_ingress_rule" "dev_maps" {
  security_group_id = aws_security_group.dev.id
  ip_protocol       = "tcp"
  from_port         = 5173
  to_port           = 5173
  cidr_ipv4         = local.s.vpc_cidr
  description       = "maps :5173 from within the VPC (VPN)"
}

resource "aws_vpc_security_group_ingress_rule" "dev_ssh" {
  security_group_id = aws_security_group.dev.id
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = local.s.vpc_cidr
  description       = "SSH from within the VPC (VPN)"
}

resource "aws_vpc_security_group_egress_rule" "dev_all" {
  security_group_id = aws_security_group.dev.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "dev" {
  ami                         = var.dev_ami_id
  instance_type               = var.dev_instance_type
  subnet_id                   = local.app_subnets[0]
  vpc_security_group_ids      = [aws_security_group.dev.id]
  associate_public_ip_address = false

  metadata_options {
    http_tokens   = "required" # IMDSv2 only
    http_endpoint = "enabled"
  }

  tags = merge(local.tags, { Name = "group5-procal-dev-box" })
}

# Let the dev box reach the (shared) RDS security group on :5432.
resource "aws_vpc_security_group_ingress_rule" "rds_from_dev" {
  security_group_id            = local.s.sg_rds_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.dev.id
  description                  = "Postgres from the dev box"
}

# ---------------------------------------------------------------------------
# DNS — point the API hostname + private names straight at the box's private
# IP. Resolvable everywhere, but only routable from inside the VPC / the VPN.
# ---------------------------------------------------------------------------
resource "aws_route53_record" "api" {
  zone_id = local.s.public_zone_id
  name    = var.api_hostname
  type    = "A"
  ttl     = 300
  records = [aws_instance.dev.private_ip]
}

resource "aws_route53_record" "internal" {
  for_each = toset(["dora", "maps"])

  zone_id = local.s.private_zone_id
  name    = "${each.value}.${local.s.private_zone_name}"
  type    = "A"
  ttl     = 300
  records = [aws_instance.dev.private_ip]
}

resource "aws_route53_record" "db_internal" {
  zone_id = local.s.private_zone_id
  name    = "db.${local.s.private_zone_name}"
  type    = "CNAME"
  ttl     = 300
  records = [module.data.db_address]
}
