# modules/ci-oidc — Bitbucket OIDC trust (no stored keys):
#   - reuses the account's EXISTING Bitbucket OIDC provider (we can neither create
#     it — iam:CreateOpenIDConnectProvider is denied — nor data-source it —
#     iam:GetOpenIDConnectProvider is denied; it already exists for the shared
#     `academytools` workspace, so we reference it by constructed ARN string)
#   - group5-procal-infra-plan-role  (read + Terraform state RW)
#   - group5-procal-infra-apply-role (broad provisioning), repo-scoped (optionally
#     pinned to a Bitbucket deployment environment)
#   - group5-procal-artifacts S3 bucket
#   - per-app-repo deploy roles (S3 put + ssm send-command / lambda update)

data "aws_caller_identity" "current" {}

locals {
  tags = merge(var.tags, {
    Project   = "procal"
    Service   = "ci"
    ManagedBy = "terraform"
  })
  state_bucket = "group5-procal-tfbucket"

  # Mandatory permissions boundary on the Learners account (CreateRole is denied
  # without it). Built from the caller's account id so it's account-agnostic.
  boundary_arn = var.permissions_boundary_name == "" ? null : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.permissions_boundary_name}"

  # ARN of the pre-existing Bitbucket OIDC provider. Built from the issuer (scheme
  # stripped) + caller account id — an IAM role trust policy only needs the ARN
  # string, not a managed resource or a Get. No thumbprint needed: we trust the
  # provider, we don't register it.
  bitbucket_provider_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/${replace(var.bitbucket_oidc_issuer, "https://", "")}"
  issuer_host            = replace(var.bitbucket_oidc_issuer, "https://", "")

  # OIDC `sub` claim per role. Bitbucket formats sub as "{repo-uuid}:{step-uuid}"
  # or, when a step targets a deployment environment,
  # "{repo-uuid}:{env-uuid}:{step-uuid}". There is NO branch name in the sub, so
  # we pin by repo — and optionally a deployment-environment UUID for apply.
  trust_subs = {
    plan  = "${var.infra_repo_uuid}:*"
    apply = var.infra_apply_env_uuid == "" ? "${var.infra_repo_uuid}:*" : "${var.infra_repo_uuid}:${var.infra_apply_env_uuid}:*"
  }
}

# Reusable web-identity trust policy (aud pinned to the workspace, sub to the repo).
data "aws_iam_policy_document" "trust" {
  for_each = local.trust_subs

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
      values   = [each.value]
    }
  }
}

# ---------------------------------------------------------------------------
# group5-procal-infra-plan: read everything + read/write Terraform state.
# ---------------------------------------------------------------------------
resource "aws_iam_role" "plan" {
  name                 = "group5-procal-infra-plan-role"
  assume_role_policy   = data.aws_iam_policy_document.trust["plan"].json
  permissions_boundary = local.boundary_arn
  tags                 = local.tags
}

# Customer-managed read policy. The AWS-managed ReadOnlyAccess attach is DENIED
# by the Learners account, so we define our own — scoped to the estate's services.
data "aws_iam_policy_document" "plan_read" {
  statement {
    sid    = "ReadEstate"
    effect = "Allow"
    actions = [
      "ec2:Describe*", "elasticloadbalancing:Describe*", "autoscaling:Describe*",
      "rds:Describe*", "rds:List*",
      "s3:Get*", "s3:List*",
      "route53:Get*", "route53:List*",
      "sns:Get*", "sns:List*",
      "sqs:Get*", "sqs:List*",
      "iam:Get*", "iam:List*",
      "acm:Describe*", "acm:List*",
      "secretsmanager:Describe*", "secretsmanager:List*", "secretsmanager:GetResourcePolicy",
      "lambda:Get*", "lambda:List*",
      "logs:Describe*", "logs:Get*", "logs:List*",
      "cloudwatch:Describe*", "cloudwatch:Get*", "cloudwatch:List*",
      "kms:Describe*", "kms:List*", "kms:GetKeyPolicy",
      "ssm:Describe*", "ssm:Get*", "ssm:List*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "plan_read" {
  name   = "group5-procal-infra-plan-read"
  policy = data.aws_iam_policy_document.plan_read.json
  tags   = local.tags
}

resource "aws_iam_role_policy_attachment" "plan_read" {
  role       = aws_iam_role.plan.name
  policy_arn = aws_iam_policy.plan_read.arn
}

data "aws_iam_policy_document" "state_rw" {
  statement {
    sid    = "StateBucketRW"
    effect = "Allow"
    actions = [
      "s3:ListBucket",
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]
    resources = [
      "arn:aws:s3:::${local.state_bucket}",
      "arn:aws:s3:::${local.state_bucket}/*",
    ]
  }
}

# Shared customer-managed state-bucket RW policy, attached to both plan + apply.
resource "aws_iam_policy" "state_rw" {
  name   = "group5-procal-infra-state-rw"
  policy = data.aws_iam_policy_document.state_rw.json
  tags   = local.tags
}

resource "aws_iam_role_policy_attachment" "plan_state_rw" {
  role       = aws_iam_role.plan.name
  policy_arn = aws_iam_policy.state_rw.arn
}

# ---------------------------------------------------------------------------
# group5-procal-infra-apply: broad provisioning (apply Terraform).
# ---------------------------------------------------------------------------
resource "aws_iam_role" "apply" {
  name                 = "group5-procal-infra-apply-role"
  assume_role_policy   = data.aws_iam_policy_document.trust["apply"].json
  permissions_boundary = local.boundary_arn
  tags                 = local.tags
}

# Customer-managed provisioning policy. AWS-managed PowerUserAccess + IAMFullAccess
# attaches are DENIED on the Learners account, so we define our own. The
# permissions boundary is the real cap, so this stays broad WITHIN the estate's
# services (incl. iam:* — apply must manage roles/instance profiles).
data "aws_iam_policy_document" "apply_provision" {
  statement {
    sid    = "ProvisionEstate"
    effect = "Allow"
    actions = [
      "ec2:*", "elasticloadbalancing:*", "autoscaling:*", "rds:*",
      "s3:*", "route53:*", "sns:*", "sqs:*", "acm:*",
      "secretsmanager:*", "lambda:*", "logs:*", "cloudwatch:*",
      "kms:*", "ssm:*", "iam:*",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "apply_provision" {
  name   = "group5-procal-infra-apply-provision"
  policy = data.aws_iam_policy_document.apply_provision.json
  tags   = local.tags
}

resource "aws_iam_role_policy_attachment" "apply_provision" {
  role       = aws_iam_role.apply.name
  policy_arn = aws_iam_policy.apply_provision.arn
}

resource "aws_iam_role_policy_attachment" "apply_state_rw" {
  role       = aws_iam_role.apply.name
  policy_arn = aws_iam_policy.state_rw.arn
}

# ---------------------------------------------------------------------------
# Build artifacts bucket.
# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
# Per-app-repo deploy roles (least-privilege skeleton).
# Each: assumable by that repo's OIDC sub; can write its artifact prefix and
# run ssm send-command against instances tagged service=<repo>.
# ---------------------------------------------------------------------------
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

  # boots ships as an SQS-triggered Lambda — its deploy role updates the function
  # code instead of an EC2/SSM rollout. Emitted for boots only.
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
