# shared/ — cross-env foundation (the "Foundation & Network" slice, owner: P1).
#
# Provisions group5-procal's per-env subnets / route tables / security groups in
# the SHARED learner VPC (VPC + IGW + NAT are REFERENCED, never created), and
# data-sources the Route53 zones + ACM cert the env roots consume. Everything
# downstream reads this via outputs.tf (the integration contract) +
# terraform_remote_state.
#
# NOTE: ci-oidc (Bitbucket OIDC roles + artifacts bucket) lives in ../bootstrap,
# not here — it's the identity CI assumes, so it must be created by the human-run
# bootstrap config that CI never applies (privilege separation).
# TODO(P3): add the sns-sqs module (event backbone) + the RDS app-cred secrets here.

locals {
  tags = {
    Project   = "procal"
    ManagedBy = "terraform"
  }
}

# Per-env subnets, route tables, and security groups in the shared VPC.
# vpc_id / nat_gateway_id default to the existing shared resources (see
# modules/network/variables.tf) — referenced, never created.
module "network" {
  source           = "../modules/network"
  vpc_id           = var.vpc_id
  nat_gateway_id   = var.nat_gateway_id
  staging_vpn_cidr = var.staging_vpn_cidr
  tags             = local.tags
}

# ---------------------------------------------------------------------------
# Existing hosted zones + ACM cert — REFERENCED, never created.
# ---------------------------------------------------------------------------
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

# ISSUED SAN cert for the maps public ALB (also covers group5-procal-api.*).
data "aws_acm_certificate" "maps" {
  domain      = "group5-procal.devopsinstitute.id"
  statuses    = ["ISSUED"]
  most_recent = true
}

