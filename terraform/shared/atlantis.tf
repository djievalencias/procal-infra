
locals {
  secret_name = "${var.name_prefix}-atlantis-sm"
}

data "aws_region" "current" {}


module "atlantis_ec2" {
  source        = "../modules/instance"
  name_prefix   = var.name_prefix
  service       = "atlantis"
  instance_type = var.atlantis_instance_type
  # 40 GB, was 20: atlantis keeps a clone + .terraform per PR per project
  # (~600 MB of providers each x 3 configs) and the full disk silently killed
  # the SSM agent on 2026-07-03 (the box's ONLY admin path). Grown out-of-band
  # via modify-volume on 2026-07-06; matched here so plans don't try to shrink
  # it back, which EBS cannot do.
  root_volume_size            = 40
  subnet_id                   = module.network.prod_public_subnet_ids[0]
  security_group_ids          = [module.network.sg_atlantis_id]
  instance_profile_name       = var.atlantis_instance_profile_name
  associate_public_ip_address = true
  # Service tag for inventory grouping ONLY (svc_atlantis) — atlantis is
  # deliberately NOT in the shared-deploy provisioning sweep: it rides the
  # mentor-owned learner-atlantis-role profile and its own user_data.
  tags = { Service = "atlantis" }
  user_data = templatefile("${path.module}/templates/atlantis-bootstrap.sh.tftpl", {
    atlantis_version   = var.atlantis_version
    atlantis_hostname  = var.atlantis_hostname
    secret_name        = local.secret_name
    secret_region      = data.aws_region.current.name
    bitbucket_user     = var.atlantis_bitbucket_user
    bitbucket_api_user = var.atlantis_bitbucket_api_user
    repo_allowlist     = var.atlantis_repo_allowlist
  })
  depends_on = [module.network]
}

resource "aws_route53_record" "atlantis" {
  zone_id = data.aws_route53_zone.public.zone_id
  name    = var.atlantis_hostname
  type    = "A"
  ttl     = 300
  records = [module.atlantis_ec2.public_ip]

  lifecycle {
    precondition {
      condition     = module.atlantis_ec2.public_ip != ""
      error_message = "module.atlantis_ec2.public_ip is empty; cannot create Route53 record."
    }
  }
}