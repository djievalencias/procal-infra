# modules/instance-iam — per-service EC2 instance role + instance profile.
#
# Every role on the Learners account MUST carry the mandatory permissions
# boundary (CreateRole is denied without it). Only CUSTOMER-MANAGED policy ARNs
# may be attached — AWS-managed attaches are denied — so var.policy_arns must be
# customer-managed (e.g. group5-procal-ssm-access-policy, *-secret-manager-policy).

data "aws_caller_identity" "current" {}

locals {
  name = "group5-procal-${var.env}-${var.service}-role"
  tags = merge(var.tags, {
    Project     = "procal"
    Environment = var.env
    Service     = var.service
    ManagedBy   = "terraform"
  })

  boundary_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.permissions_boundary_name}"
}

resource "aws_iam_role" "this" {
  name                 = local.name
  permissions_boundary = local.boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { Service = "ec2.amazonaws.com" }
      }
    ]
  })

  tags = merge(local.tags, { Name = local.name })
}

resource "aws_iam_instance_profile" "this" {
  name = local.name
  role = aws_iam_role.this.name
  tags = merge(local.tags, { Name = local.name })
}

# Attach each customer-managed policy ARN.
resource "aws_iam_role_policy_attachment" "this" {
  for_each   = toset(var.policy_arns)
  role       = aws_iam_role.this.name
  policy_arn = each.value
}
