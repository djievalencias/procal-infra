# Cross-env foundation: the per-env network (via modules/network) plus the
# Route53 zones and ACM cert the env roots consume. The env roots read it all
# through outputs.tf via terraform_remote_state.
#
# ci-oidc lives in ../bootstrap, not here, so CI can't manage the identity it assumes.

locals {
  tags = {
    Project   = "procal"
    ManagedBy = "terraform"
  }
}

# Per-env network. Self-owned VPC (10.20.0.0/16) + IGW + single NAT + subnets/RTs.
module "network" {
  source           = "../modules/network"
  vpc_cidr         = var.vpc_cidr
  staging_vpn_cidr = var.staging_vpn_cidr
  tags             = local.tags
}

# Hosted zones + ACM cert: referenced, not created.
data "aws_route53_zone" "public" {
  name         = "devopsinstitute.id"
  private_zone = false
}

data "aws_route53_zone" "procal" {
  name         = "procal.devopsinstitute.id"
  private_zone = false
}

data "aws_route53_zone" "private" {
  name         = "private.devopsinstitute.id"
  private_zone = true
}

# SAN cert for the maps public ALB (also covers group5-procal-api.*).
data "aws_acm_certificate" "maps" {
  domain      = "group5-procal.devopsinstitute.id"
  statuses    = ["ISSUED"]
  most_recent = true
}

