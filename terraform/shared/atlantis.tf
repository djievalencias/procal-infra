
locals {
  secret_name = "${var.name_prefix}-atlantis-sm"
}

data "http" "atlassian_ip_ranges" {
  url = "https://ip-ranges.atlassian.com/"
}

locals {
  _atlassian_egress_cidrs = [
    for item in jsondecode(data.http.atlassian_ip_ranges.response_body).items :
    item.cidr
    if contains(item.direction, "egress") && can(cidrhost(item.cidr, 0)) && !strcontains(item.cidr, ":")
  ]
  atlantis_alb_cidrs = length(var.atlantis_bitbucket_ip_cidrs) > 0 ? var.atlantis_bitbucket_ip_cidrs : local._atlassian_egress_cidrs
}

resource "aws_iam_policy" "atlantis_assume" {
  name        = "${var.name_prefix}-atlantis-assume-policy"
  description = "Allow the Atlantis instance role to assume the unboundaried learner-atlantis-role."
  tags        = { Name = "${var.name_prefix}-atlantis-assume-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "AssumeAtlantisRole"
      Effect   = "Allow"
      Action   = "sts:AssumeRole"
      Resource = var.atlantis_role_arn
    }]
  })
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

resource "aws_iam_policy" "atlantis_secret_read" {
  name        = "${var.name_prefix}-atlantis-secret-read-policy"
  description = "Read the Atlantis credentials secret (Bitbucket token + webhook secret)."
  tags        = { Name = "${var.name_prefix}-atlantis-secret-read-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "ReadAtlantisSecret"
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = "arn:aws:secretsmanager:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:secret:${local.secret_name}-*"
    }]
  })
}

resource "aws_iam_policy" "atlantis_certbot_dns" {
  name        = "${var.name_prefix}-atlantis-certbot-dns-policy"
  description = "certbot DNS-01: write ACME TXT records in the public Route53 zone."
  tags        = { Name = "${var.name_prefix}-atlantis-certbot-dns-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ChangeRecordsInPublicZone"
        Effect   = "Allow"
        Action   = ["route53:ChangeResourceRecordSets"]
        Resource = "arn:aws:route53:::hostedzone/${data.aws_route53_zone.public.zone_id}"
      },
      {
        Sid      = "ListAndPollChanges"
        Effect   = "Allow"
        Action   = ["route53:ListHostedZones", "route53:GetChange"]
        Resource = "*"
      }
    ]
  })
}

module "iam_atlantis" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "atlantis"
  policy_arns = {
    ssm    = aws_iam_policy.ssm_access.arn
    assume = aws_iam_policy.atlantis_assume.arn
    secret = aws_iam_policy.atlantis_secret_read.arn
    dns    = aws_iam_policy.atlantis_certbot_dns.arn
  }
}

module "atlantis_ec2" {
  source                      = "../modules/instance"
  name_prefix                 = var.name_prefix
  service                     = "atlantis"
  instance_type               = var.atlantis_instance_type
  root_volume_size            = 20
  subnet_id                   = module.network.prod_public_subnet_ids[0]
  security_group_ids          = [module.network.sg_atlantis_id]
  instance_profile_name       = module.iam_atlantis.instance_profile_name
  associate_public_ip_address = true
  user_data = templatefile("${path.module}/templates/atlantis-bootstrap.sh.tftpl", {
    atlantis_version  = var.atlantis_version
    atlantis_hostname = var.atlantis_hostname
    secret_name       = local.secret_name
    secret_region     = data.aws_region.current.name
    bitbucket_user    = var.atlantis_bitbucket_user
    repo_allowlist    = var.atlantis_repo_allowlist
  })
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