# Unit tests for the shared foundation root — plan-only, fully mocked AWS.
# No real AWS calls / credentials. Run from shared/:
#   terraform init -backend=false && terraform test
#
# Network internals are covered by modules/network/tests; here we assert the
# shared-specific resources + the *shape* of the outputs contract P2/P3 consume.

# Valid JSON / ARN defaults so the openvpn_iam (instance-iam) module's IAM data
# sources pass the provider's validators (mock strings otherwise fail them).
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = jsonencode({ Version = "2012-10-17", Statement = [] }) }
  }
  mock_data "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::092201262369:policy/LearnerRoleBoundary-Ch1" }
  }
}

run "ssm_policy_is_customer_managed" {
  command = plan

  assert {
    condition     = aws_iam_policy.ssm_access.name == "group5-procal-ssm-access-policy"
    error_message = "Shared SSM policy name drifted (instance roles attach it by name)."
  }
}

run "iam_policies_grant_expected_actions" {
  command = plan

  assert {
    condition     = contains(jsondecode(aws_iam_policy.ssm_access.policy).Statement[0].Action, "ssm:GetParameter")
    error_message = "ssm_access must allow ssm:GetParameter."
  }
  assert {
    condition     = contains(jsondecode(aws_iam_policy.ssm_access.policy).Statement[0].Action, "ssmmessages:OpenDataChannel")
    error_message = "ssm_access must allow the ssmmessages channel actions (Session Manager)."
  }
  assert {
    condition     = contains(jsondecode(aws_iam_policy.ssm_access.policy).Statement[0].Action, "ec2messages:GetMessages")
    error_message = "ssm_access must allow the ec2messages actions (Session Manager)."
  }

  assert {
    condition     = jsondecode(aws_iam_policy.s3_read["dora"].policy).Statement[0].Action == ["s3:GetObject"]
    error_message = "s3_read must grant only s3:GetObject (read-only artifact pulls)."
  }
}

run "outputs_contract_subnet_shapes" {
  command = plan

  assert {
    condition     = length(output.staging_private_subnet_ids) == 2
    error_message = "Contract must export exactly 2 staging private subnets."
  }
  assert {
    condition     = length(output.prod_public_subnet_ids) == 2
    error_message = "Contract must export exactly 2 prod public subnets."
  }
  assert {
    condition     = length(output.prod_private_subnet_ids) == 2
    error_message = "Contract must export exactly 2 prod private subnets."
  }
}
