# Cross-env foundation: the per-env network (via modules/network) plus the
# Route53 zones and ACM cert the env roots consume. The env roots read it all
# through outputs.tf via terraform_remote_state.
#
# ci-oidc lives in ../bootstrap, not here, so CI can't manage the identity it assumes.

# Per-env network. Self-owned VPC (10.20.0.0/16) + IGW + single NAT + subnets/RTs.
# Tags come from providers.tf default_tags (Project/Challenge/Group/Terraform/
# Owner/Environment) + the network module's own tagging — no local.tags needed.
module "network" {
  source           = "../modules/network"
  vpc_cidr         = var.vpc_cidr
  staging_vpn_cidr = var.staging_vpn_cidr
  # Self-updating from Atlassian's IP feed (local.atlantis_alb_cidrs in
  # atlantis-alb.tf); the var is an optional override.
  atlantis_bitbucket_ip_cidrs = local.atlantis_alb_cidrs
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

