# Atlantis identity + compute (the ingress ALB is in atlantis-alb.tf).
#
# Atlantis runs Terraform by ASSUMING the unboundaried, mentor-owned
# learner-atlantis-role (var.atlantis_role_arn) — boundaried roles can't do
# Route 53, so Atlantis's own instance role only needs sts:AssumeRole to it.
#
# Runs as a binary under systemd. Reuses the generic instance + instance-iam
# modules. The EC2's user_data INSTALLS atlantis but leaves the service STOPPED;
# activation (populate the secret, finish the systemd ExecStart + start it,
# atlantis.yaml, webhook) is Phase 3 — see docs/atlantis/setup.md.

# Customer-managed policy: allow assuming the mentor-owned Atlantis role.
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

# Read the Atlantis credentials secret (created in bootstrap as
# "group5-procal-atlantis"). Scoped by the known name + "-*" so we don't have to
# read bootstrap's LOCAL state. The "-*" covers Secrets Manager's random suffix.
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
      Resource = "arn:aws:secretsmanager:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:secret:${var.name_prefix}-atlantis-*"
    }]
  })
}

# Atlantis instance role + profile (boundary + SSM via the shared policy, plus
# the assume-role and secret-read policies above).
module "iam_atlantis" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "atlantis"
  policy_arns = {
    ssm    = aws_iam_policy.ssm_access.arn
    assume = aws_iam_policy.atlantis_assume.arn
    secret = aws_iam_policy.atlantis_secret_read.arn
  }
}

# The Atlantis EC2 — private subnet, no public IP, SSM-managed.
# user_data INSTALLS atlantis but leaves the service stopped (Phase 1); the
# secret name is passed so Phase 3 config can read it from Secrets Manager.
module "atlantis_ec2" {
  source                      = "../modules/instance"
  name_prefix                 = var.name_prefix
  service                     = "atlantis"
  instance_type               = var.atlantis_instance_type
  root_volume_size            = 20
  subnet_id                   = module.network.staging_private_subnet_ids[0]
  security_group_ids          = [module.network.sg_atlantis_id]
  instance_profile_name       = module.iam_atlantis.instance_profile_name
  associate_public_ip_address = false
  user_data = templatefile("${path.module}/templates/atlantis-bootstrap.sh.tftpl", {
    atlantis_version = var.atlantis_version
    atlantis_hostname = var.atlantis_hostname
    secret_name      = "${var.name_prefix}-atlantis-secret"
    secret_region    = data.aws_region.current.name
    bitbucket_user   = var.atlantis_bitbucket_user
    repo_allowlist   = var.atlantis_repo_allowlist
  })
}