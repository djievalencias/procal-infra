mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = jsonencode({
        Version = "2012-10-17"
        Statement = [{
          Effect    = "Allow"
          Action    = "sts:AssumeRole"
          Principal = { Service = "ec2.amazonaws.com" }
        }]
      })
    }
  }
  mock_data "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::092201262369:policy/LearnerRoleBoundary-Ch1" }
  }
}

variables {
  name_prefix = "group5-procal"
  service     = "maps"
  policy_arns = {
    ssm    = "arn:aws:iam::092201262369:policy/group5-procal-ssm"
    s3     = "arn:aws:iam::092201262369:policy/group5-procal-s3"
    secret = "arn:aws:iam::092201262369:policy/group5-procal-secret"
    sqs    = "arn:aws:iam::092201262369:policy/group5-procal-sqs"
  }
}

# Names follow the <name_prefix>-<service>-{role,instance-profile} convention.
run "name_convention" {
  command = plan

  assert {
    condition     = aws_iam_role.this.name == "group5-procal-maps-role"
    error_message = "role name should be <name_prefix>-<service>-role."
  }
  assert {
    condition     = aws_iam_instance_profile.this.name == "group5-procal-maps-instance-profile"
    error_message = "instance profile name should be <name_prefix>-<service>-instance-profile."
  }
  assert {
    condition     = aws_iam_role.this.tags["Name"] == "group5-procal-maps-role"
    error_message = "role Name tag drifted."
  }
  assert {
    condition     = aws_iam_instance_profile.this.tags["Name"] == "group5-procal-maps-instance-profile"
    error_message = "instance profile Name tag drifted."
  }
}

# The hard rule: every role MUST carry the LearnerRoleBoundary-Ch1 boundary.
run "carries_permissions_boundary" {
  command = plan

  assert {
    condition     = endswith(aws_iam_role.this.permissions_boundary, ":policy/LearnerRoleBoundary-Ch1")
    error_message = "role MUST carry the LearnerRoleBoundary-Ch1 permissions boundary."
  }
}

run "policy_arns_attached" {
  command = plan

  assert {
    condition     = length(aws_iam_role_policy_attachment.this) == length(var.policy_arns)
    error_message = "should create one attachment per policy_arns entry."
  }

  assert {
    condition     = alltrue([for k, arn in var.policy_arns : aws_iam_role_policy_attachment.this[k].policy_arn == arn])
    error_message = "each policy_arns entry must be attached under its own key with the right ARN."
  }
}