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
    ssm    = aws_iam_policy.ssm_access.arn
    deploy = aws_iam_policy.gitea_runner_deploy.arn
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
# Gitea Actions deploy lanes: the runner's instance role carries the deploy
# permissions DIRECTLY — the union of the three per-app policies in bootstrap's
# ci-oidc module. Gitea Actions has no OIDC id-token facility, and an
# AssumeRole hop into the per-app deploy roles is impossible too: the mandatory
# LearnerRoleBoundary-Ch1 allows no sts:* action at all, so any sts:AssumeRole
# grant on a boundaried role is inert (the deploy roles' runner-trust
# statements exist but can never be exercised — left in place because removing
# them needs iam:UpdateAssumeRolePolicy, denied to every identity we hold).
# Consequence, accepted: per-app isolation is lost on this runner — any job on
# the box can deploy any of the three apps. All three repos share this runner,
# and Bitbucket's per-app isolation came from OIDC sub claims Gitea can't mint.
data "aws_caller_identity" "current" {}

resource "aws_iam_policy" "gitea_runner_deploy" {
  name        = "${var.name_prefix}-gitea-runner-deploy-policy"
  description = "Gitea Actions staging-deploy lanes: artifact publish, staging pointer write, fleet converge, boots Lambda update (union of the per-app deploy roles; direct because the boundary blocks sts:AssumeRole)."
  tags        = { Name = "${var.name_prefix}-gitea-runner-deploy-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ArtifactPut"
        Effect = "Allow"
        Action = ["s3:PutObject", "s3:GetObject"]
        Resource = [
          for app in ["maps", "dora", "boots"] :
          "arn:aws:s3:::group5-procal-artifacts/${app}/*"
        ]
      },
      {
        Sid      = "SsmSendCommand"
        Effect   = "Allow"
        Action   = ["ssm:SendCommand", "ssm:GetCommandInvocation", "ssm:ListCommandInvocations"]
        Resource = "*"
      },
      {
        Sid      = "SsmGetParameter"
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:GetParameters"]
        Resource = "arn:aws:ssm:*:${data.aws_caller_identity.current.account_id}:parameter/group5-procal/*"
      },
      {
        # ADR 0001: staging pointers only — the PROD pointer stays exclusive to
        # the infra prod-deploy pipeline, exactly as on the Bitbucket roles.
        Sid    = "SsmPutStagingPointer"
        Effect = "Allow"
        Action = ["ssm:PutParameter"]
        Resource = [
          for app in ["maps", "dora", "boots"] :
          "arn:aws:ssm:*:${data.aws_caller_identity.current.account_id}:parameter/group5-procal/staging/${app}/current-sha"
        ]
      },
      {
        Sid      = "LambdaUpdate"
        Effect   = "Allow"
        Action   = ["lambda:UpdateFunctionCode", "lambda:UpdateFunctionConfiguration", "lambda:GetFunction"]
        Resource = "arn:aws:lambda:*:${data.aws_caller_identity.current.account_id}:function:group5-procal-*-boots"
      }
    ]
  })
}
