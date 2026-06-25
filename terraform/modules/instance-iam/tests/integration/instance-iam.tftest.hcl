# Integration test for modules/instance-iam — proves real IAM role creation with the
# LearnerRoleBoundary-Ch1 permissions boundary and instance profile creation succeed in this account.
# (The mock unit tests cannot verify this; the boundary + customer-managed-only restriction is account-enforced.)
# Uses policy_arns = {} so no policy attachments are needed — the test is fully self-contained.
#
# Run (real AWS, creates+destroys):
#   AWS_REGION=ap-southeast-3 AWS_PROFILE=092201262369_AWS-Learners-Permission \
#     terraform -chdir=terraform/modules/instance-iam test -test-directory=tests/integration

provider "aws" {}

variables {
  name_prefix = "group5-procal-inttest"
  service     = "inttest"
  policy_arns = {}
}

run "role_created_with_boundary" {
  command = apply

  assert {
    condition     = aws_iam_role.this.arn != ""
    error_message = "IAM role ARN must be non-empty after apply."
  }

  assert {
    condition     = endswith(aws_iam_role.this.permissions_boundary, ":policy/LearnerRoleBoundary-Ch1")
    error_message = "role MUST carry the LearnerRoleBoundary-Ch1 permissions boundary."
  }

  assert {
    condition     = aws_iam_role.this.name == "group5-procal-inttest-inttest-role"
    error_message = "role name must follow <name_prefix>-<service>-role."
  }
}

run "instance_profile_created" {
  command = apply

  assert {
    condition     = aws_iam_instance_profile.this.arn != ""
    error_message = "instance profile ARN must be non-empty after apply."
  }

  assert {
    condition     = aws_iam_instance_profile.this.name == "group5-procal-inttest-inttest-instance-profile"
    error_message = "instance profile name must follow <name_prefix>-<service>-instance-profile."
  }
}
