# Unit tests for the shared foundation root — plan-only, fully mocked AWS.
# No real AWS calls / credentials. Run from shared/:
#   terraform init -backend=false && terraform test
#
# Network internals are covered by modules/network/tests; here we assert the
# shared-specific resources + the *shape* of the outputs contract P2/P3 consume.

mock_provider "aws" {}

run "ssm_policy_is_customer_managed" {
  command = plan

  assert {
    condition     = aws_iam_policy.ssm_access.name == "group5-procal-ssm-access-policy"
    error_message = "Shared SSM policy name drifted (instance roles attach it by name)."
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
