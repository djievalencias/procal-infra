# modules/instance-iam — per-service EC2 instance role + profile.
#
# Mechanism only:
#   - an IAM role trusted by the EC2 service,
#   - carrying the account-required LearnerRoleBoundary-Ch1 permissions boundary,
#   - with the caller's customer-managed policy ARNs attached,
#   - wrapped in an instance profile (what an instance/launch template references).
#
# Per-service permission DECISIONS live in shared/ and arrive via var.policy_arns.

locals {
  service_name_prefix = "${var.name_prefix}-${var.service}"

  role_name             = "${local.service_name_prefix}-role"
  instance_profile_name = "${local.service_name_prefix}-instance-profile"

  role_tags             = { Name = local.role_name }
  instance_profile_tags = { Name = local.instance_profile_name }
}

data "aws_iam_policy" "boundary" {
  name = var.permissions_boundary_name
}

data "aws_iam_policy_document" "assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name                 = local.role_name
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  permissions_boundary = data.aws_iam_policy.boundary.arn
  tags                 = local.role_tags
}

resource "aws_iam_role_policy_attachment" "this" {
  for_each   = toset(var.policy_arns)
  role       = aws_iam_role.this.name
  policy_arn = each.value
}

resource "aws_iam_instance_profile" "this" {
  name = local.instance_profile_name
  role = aws_iam_role.this.name
  tags = local.instance_profile_tags
}