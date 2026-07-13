# Build-artifacts bucket + per-app Bitbucket OIDC deploy roles.
#
# No infra plan/apply role here: the boundary blocks route53, so infra CI assumes
# the mentor's unboundaried learner-atlantis-role instead. Reuses the existing
# Bitbucket OIDC provider by ARN.

data "aws_caller_identity" "current" {}

locals {
  tags = merge(var.tags, {
    Service   = "ci"
    ManagedBy = "terraform"
  })
  boundary_arn           = var.permissions_boundary_name == "" ? null : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.permissions_boundary_name}"
  bitbucket_provider_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/${replace(var.bitbucket_oidc_issuer, "https://", "")}"
  issuer_host            = replace(var.bitbucket_oidc_issuer, "https://", "")
}

# Build-artifacts bucket
module "artifacts_s3" {
  source                             = "../s3"
  bucket_name                        = "group5-procal-artifacts"
  versioning                         = true
  noncurrent_version_expiration_days = 30
}

# Adopt the previously-inline bucket resources into module.artifacts_s3 WITHOUT
# destroy/recreate. moved blocks operate on STATE ADDRESSES (not values), so they
# reference the module's internal resource address directly — this is the one
# legitimate place to do so (no output needed).
# NOTE: the old inline setup had no bucket policy; the module adds a TLS-only one,
# which is a NEW resource (expected as "1 to add" in the plan, not a move).
moved {
  from = aws_s3_bucket.artifacts
  to   = module.artifacts_s3.aws_s3_bucket.this
}
moved {
  from = aws_s3_bucket_versioning.artifacts
  to   = module.artifacts_s3.aws_s3_bucket_versioning.this
}
moved {
  from = aws_s3_bucket_public_access_block.artifacts
  to   = module.artifacts_s3.aws_s3_bucket_public_access_block.this
}
moved {
  from = aws_s3_bucket_lifecycle_configuration.artifacts
  to   = module.artifacts_s3.aws_s3_bucket_lifecycle_configuration.this[0]
}

# Per-app deploy roles, assumed by each app's Bitbucket pipeline.
data "aws_iam_policy_document" "app_trust" {
  for_each = var.app_repos

  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [local.bitbucket_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.issuer_host}:aud"
      values   = [var.bitbucket_oidc_audience]
    }

    condition {
      test     = "StringLike"
      variable = "${local.issuer_host}:sub"
      values   = [each.value == "" ? "*" : "${each.value}:*"]
    }
  }

  # Gitea Actions can't mint OIDC id-tokens, so its deploy lanes reach these
  # roles by plain AssumeRole from the runner box's instance role instead.
  dynamic "statement" {
    for_each = length(var.runner_trust_role_arns) > 0 ? [1] : []
    content {
      effect  = "Allow"
      actions = ["sts:AssumeRole"]
      principals {
        type        = "AWS"
        identifiers = var.runner_trust_role_arns
      }
    }
  }
}

data "aws_iam_policy_document" "app_deploy" {
  for_each = var.app_repos

  statement {
    sid       = "ArtifactPut"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${module.artifacts_s3.bucket_arn}/${each.key}/*"]
  }

  statement {
    sid       = "SsmSendCommand"
    effect    = "Allow"
    actions   = ["ssm:SendCommand", "ssm:GetCommandInvocation", "ssm:ListCommandInvocations"]
    resources = ["*"]
  }

  statement {
    sid       = "SsmGetParameter"
    effect    = "Allow"
    actions   = ["ssm:GetParameter", "ssm:GetParameters"]
    resources = ["arn:aws:ssm:*:${data.aws_caller_identity.current.account_id}:parameter/group5-procal/*"]
  }

  # ADR 0001: the app CI is the STAGING pointer's writer (it publishes the
  # artifact, then points staging at it). Scoped to this app's staging pointer
  # only — the PROD pointer is written exclusively by the infra prod-deploy
  # pipeline, so no prod write is granted here.
  statement {
    sid       = "SsmPutStagingPointer"
    effect    = "Allow"
    actions   = ["ssm:PutParameter"]
    resources = ["arn:aws:ssm:*:${data.aws_caller_identity.current.account_id}:parameter/group5-procal/staging/${each.key}/current-sha"]
  }

  # boots is an SQS-triggered Lambda: its deploy role updates the function code
  # instead of doing an EC2/SSM rollout.
  dynamic "statement" {
    for_each = each.key == "boots" ? [1] : []
    content {
      sid       = "LambdaUpdate"
      effect    = "Allow"
      actions   = ["lambda:UpdateFunctionCode", "lambda:UpdateFunctionConfiguration", "lambda:GetFunction"]
      resources = ["arn:aws:lambda:*:${data.aws_caller_identity.current.account_id}:function:group5-procal-*-boots"]
    }
  }
}

resource "aws_iam_role" "app_deploy" {
  for_each             = var.app_repos
  name                 = "group5-procal-deploy-${each.key}-role"
  assume_role_policy   = data.aws_iam_policy_document.app_trust[each.key].json
  permissions_boundary = local.boundary_arn
  tags                 = merge(local.tags, { Service = each.key })
}

resource "aws_iam_policy" "app_deploy" {
  for_each = var.app_repos
  name     = "group5-procal-deploy-${each.key}-policy"
  policy   = data.aws_iam_policy_document.app_deploy[each.key].json
  tags     = merge(local.tags, { Service = each.key })
}

resource "aws_iam_role_policy_attachment" "app_deploy" {
  for_each   = var.app_repos
  role       = aws_iam_role.app_deploy[each.key].name
  policy_arn = aws_iam_policy.app_deploy[each.key].arn
}
