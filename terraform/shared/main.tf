# Cross-env foundation: the per-env network (via modules/network) plus the
# Route53 zones and ACM cert the env roots consume. The env roots read it all
# through outputs.tf via terraform_remote_state.
#
# ci-oidc lives in ../bootstrap, not here, so CI can't manage the identity it assumes.

# Per-env network. Self-owned VPC (10.20.0.0/16) + IGW + single NAT + subnets/RTs.
# Tags come from providers.tf default_tags (Project/Challenge/Group/Terraform/
# Owner/Environment) + the network module's own tagging — no local.tags needed.
module "network" {
  source                      = "../modules/network"
  vpc_cidr                    = var.vpc_cidr
  staging_vpn_cidr            = var.staging_vpn_cidr
  atlantis_bitbucket_ip_cidrs = var.atlantis_bitbucket_ip_cidrs
}

# Hosted zones + ACM cert: referenced, not created — EXCEPT procal (below).
data "aws_route53_zone" "public" {
  name         = "devopsinstitute.id"
  private_zone = false
}

# procal.devopsinstitute.id was deleted out-of-band (2026-07: the shared plan
# started failing "no matching Hosted Zone found"; the parent zone still held
# the orphaned NS delegation). Recreated as a MANAGED resource so a future
# deletion shows up as drift in `terraform plan` instead of breaking the data
# source. Applied via the pipeline (learner-atlantis-role has Route 53 write;
# the local SSO identity is read-only).
resource "aws_route53_zone" "procal" {
  name    = "procal.devopsinstitute.id"
  comment = "group5 procal public zone (restored after out-of-band deletion)"
  tags    = { Name = "procal.devopsinstitute.id" }
}

# Re-point the parent's NS delegation at the recreated zone's NEW name servers.
# allow_overwrite adopts the stale record left behind by the deletion (it still
# lists the dead zone's name servers — public DNS is broken until this applies).
resource "aws_route53_record" "procal_ns" {
  zone_id         = data.aws_route53_zone.public.zone_id
  name            = "procal.devopsinstitute.id"
  type            = "NS"
  ttl             = 300
  records         = aws_route53_zone.procal.name_servers
  allow_overwrite = true
}

# OUR OWN private zone — deliberately the same name as the mentor's shared one
# (split-horizon: private zone names collide freely; only VPC association gives
# them meaning). The mentor's copy is associated exclusively with the old
# 172.31 VPC, and no identity we hold may associate it with ours
# (route53:AssociateVPCWithHostedZone denied for local SSO AND the atlantis
# role — both proven 2026-07-06). Owning the zone makes *.private resolvable
# from this VPC (VPN clients and the staging boxes themselves) with no mentor
# dependency. Trade-off: this VPC can't resolve OTHER groups' *.private names —
# we use none of them.
resource "aws_route53_zone" "private" {
  name    = "private.devopsinstitute.id"
  comment = "group5-procal split-horizon private zone (self-owned; mentor zone not associable)"

  vpc {
    vpc_id = module.network.vpc_id
  }
}

