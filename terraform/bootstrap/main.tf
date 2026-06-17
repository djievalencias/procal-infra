# bootstrap/ — one-time, LOCAL state (see providers.tf: no backend block).
#
# Creates the S3 bucket that backs every other Terraform config's
# `backend "s3"` (with use_lockfile = true; NO DynamoDB lock table —
# S3-native conditional-write locking, Terraform >= 1.10).
#
# Apply this ONCE by a human/bootstrap identity, before anything else:
#   cd bootstrap && terraform init && terraform apply
# Thereafter the local terraform.tfstate here can be committed or
# migrated into the bucket it just created.

locals {
  # Confluence-specified Terraform state bucket name.
  state_bucket = "group5-procal-bucket"
}

resource "aws_s3_bucket" "tfstate" {
  bucket = local.state_bucket

  tags = {
    Name = local.state_bucket
  }
}

resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# TLS-only bucket policy: deny any request not over HTTPS.
data "aws_iam_policy_document" "tfstate_tls_only" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    resources = [
      aws_s3_bucket.tfstate.arn,
      "${aws_s3_bucket.tfstate.arn}/*",
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id
  policy = data.aws_iam_policy_document.tfstate_tls_only.json

  depends_on = [aws_s3_bucket_public_access_block.tfstate]
}

output "state_bucket" {
  description = "Name of the Terraform state bucket; use as `bucket` in every backend.tf."
  value       = aws_s3_bucket.tfstate.id
}

# ---------------------------------------------------------------------------
# Packer build instance profile. Packer reaches the transient build instance
# over the SSM communicator, so that instance needs an instance profile with
# SSM-core perms. Created HERE (not in shared) because `bake-amis` must run
# BEFORE `apply shared` (shared consumes the ops AMIs) — so the profile has to
# exist before shared does. Customer-managed policy + the mandatory boundary
# (AWS-managed policy attaches are denied on the Learners account).
# ---------------------------------------------------------------------------
data "aws_caller_identity" "current" {}

variable "permissions_boundary_name" {
  type        = string
  default     = "LearnerRoleBoundary-Ch1"
  description = "Mandatory IAM permissions boundary on the Learners account."
}

resource "aws_iam_policy" "packer_ssm" {
  name        = "group5-procal-packer-ssm-policy"
  description = "SSM core for the Packer build instance (SSM communicator)."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "ssm:UpdateInstanceInformation",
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
      }
    ]
  })
}

resource "aws_iam_role" "packer_build" {
  name                 = "group5-procal-packer-build-role"
  permissions_boundary = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.permissions_boundary_name}"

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

  tags = { Name = "group5-procal-packer-build-role" }
}

resource "aws_iam_role_policy_attachment" "packer_ssm" {
  role       = aws_iam_role.packer_build.name
  policy_arn = aws_iam_policy.packer_ssm.arn
}

resource "aws_iam_instance_profile" "packer_build" {
  name = "group5-procal-packer-build-role"
  role = aws_iam_role.packer_build.name
  tags = { Name = "group5-procal-packer-build-role" }
}

output "packer_instance_profile" {
  description = "Instance profile the packer/*.pkr.hcl templates attach to the build instance."
  value       = aws_iam_instance_profile.packer_build.name
}
