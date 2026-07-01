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

module "iam_grafana" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "grafana"
  policy_arns = {
    ssm = aws_iam_policy.ssm_access.arn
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