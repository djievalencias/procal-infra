# Build-artifacts bucket + per-app Bitbucket OIDC deploy roles.
#
# No infra plan/apply role here: the boundary blocks route53, so infra CI assumes
# the mentor's unboundaried learner-atlantis-role instead. Reuses the existing
# Bitbucket OIDC provider by ARN.

data "aws_caller_identity" "current" {}

locals {
  tags = merge(var.tags, {
    Project   = "procal"
    Service   = "ci"
    ManagedBy = "terraform"
  })
  boundary_arn           = var.permissions_boundary_name == "" ? null : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.permissions_boundary_name}"
  bitbucket_provider_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/${replace(var.bitbucket_oidc_issuer, "https://", "")}"
  issuer_host            = replace(var.bitbucket_oidc_issuer, "https://", "")
}

# Build-artifacts bucket.
resource "aws_s3_bucket" "artifacts" {
  bucket = "group5-procal-artifacts"
  tags   = merge(local.tags, { Name = "group5-procal-artifacts" })
}

resource "aws_s3_bucket_versioning" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
  }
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
}

data "aws_iam_policy_document" "app_deploy" {
  for_each = var.app_repos

  statement {
    sid       = "ArtifactPut"
    effect    = "Allow"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${aws_s3_bucket.artifacts.arn}/${each.key}/*"]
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
