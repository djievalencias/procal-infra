resource "aws_iam_policy" "ssm_access" {
  name        = "${var.name_prefix}-ssm-access-policy"
  description = "SSM core (Session Manager + parameter reads) for procal instance roles."
  tags        = { Name = "${var.name_prefix}-ssm-access-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "SsmCore"
      Effect = "Allow"
      Action = [
        "ssm:UpdateInstanceInformation",
        "ssm:GetParameter",
        "ssm:GetParameters",
        "ssm:GetParametersByPath",
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel",
        "ec2messages:AcknowledgeMessage",
        "ec2messages:DeleteMessage",
        "ec2messages:FailMessage",
        "ec2messages:GetEndpoint",
        "ec2messages:GetMessages",
        "ec2messages:SendReply"
      ]
      Resource = "*"
    }]
  })
}

data "aws_s3_bucket" "artifacts" {
  bucket = "group5-procal-artifacts"
}

locals {
  artifact_services = ["dora", "maps", "boots"]
}

resource "aws_iam_policy" "s3_read" {
  for_each    = toset(local.artifact_services)
  name        = "${var.name_prefix}-${each.key}-s3-policy"
  description = "Read ${each.key}'s build artifacts from the shared artifacts bucket."
  tags        = { Name = "${var.name_prefix}-${each.key}-s3-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadOwnArtifacts"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "${data.aws_s3_bucket.artifacts.arn}/${each.key}/*"
      }
    ]
  })
}

module "iam_sonarqube" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "sonarqube"
  policy_arns = {
    ssm = aws_iam_policy.ssm_access.arn
  }
}

resource "aws_iam_policy" "grafana_s3" {
  name        = "${var.name_prefix}-grafana-s3-policy"
  description = "Loki/Mimir/Tempo object storage in the grafana observability bucket."
  tags        = { Name = "${var.name_prefix}-grafana-s3-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = module.grafana_bucket.bucket_arn
      },
      {
        Sid      = "ObjectRW"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${module.grafana_bucket.bucket_arn}/*"
      }
    ]
  })
}

module "iam_grafana" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "grafana"
  policy_arns = {
    ssm = aws_iam_policy.ssm_access.arn
    s3  = aws_iam_policy.grafana_s3.arn
  }
}

module "iam_bitbucket_runner" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "bitbucket-runner"
  policy_arns = {
    ssm = aws_iam_policy.ssm_access.arn
  }
}

module "iam_gitea_runner" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "gitea-runner"
  policy_arns = {
    ssm           = aws_iam_policy.ssm_access.arn
    assume_deploy = aws_iam_policy.gitea_runner_assume_deploy.arn
  }
}

# Instance profile for the ephemeral Packer build instance (prod-bake). Carries
# only SSM core so `packer build` connects over Session Manager (no public SSH /
# bastion). Profile name is stable — packer/app.pkr.hcl references it by name.
module "iam_packer_build" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "packer-build"
  policy_arns = {
    ssm = aws_iam_policy.ssm_access.arn
  }
}
# Gitea Actions deploy lanes: the runner's job containers assume the per-app
# deploy roles (bootstrap's ci-oidc module) directly — Gitea Actions has no
# OIDC id-token facility, so instance-profile -> AssumeRole replaces Bitbucket's
# web-identity federation. Scoped to exactly the three deploy roles; the other
# half of the handshake (the roles' trust policies naming this runner role) is
# ci-oidc's runner_trust_role_arns.
data "aws_caller_identity" "current" {}

resource "aws_iam_policy" "gitea_runner_assume_deploy" {
  name        = "${var.name_prefix}-gitea-runner-assume-deploy-policy"
  description = "Allow the Gitea Actions runner to assume the per-app deploy roles."
  tags        = { Name = "${var.name_prefix}-gitea-runner-assume-deploy-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "AssumeAppDeployRoles"
      Effect = "Allow"
      Action = "sts:AssumeRole"
      Resource = [
        for app in ["maps", "dora", "boots"] :
        "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/group5-procal-deploy-${app}-role"
      ]
    }]
  })
}
