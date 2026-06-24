# Unit tests for the bootstrap config — plan-only, fully mocked AWS.
# No real AWS calls / credentials. Run from bootstrap/:
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  # bootstrap plans module.ci_oidc (IAM); give the mock valid-shaped values so
  # the IAM policy-JSON + account-id validators pass under a fully-mocked provider.
  mock_data "aws_iam_policy_document" {
    defaults = { json = jsonencode({ Version = "2012-10-17", Statement = [] }) }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "092201262369" }
  }
}

# The state bucket moved into module.tfstate_s3 — its hardening (versioning, SSE,
# public-access-block, force_destroy=false) is asserted in modules/s3/tests, and
# its real name is validated against AWS at apply. From bootstrap we can only see
# module OUTPUTS, and under a mocked provider a bucket id is a random string — so
# the meaningful bootstrap-level invariant we can assert is the CI wiring: one
# Bitbucket OIDC deploy role per app repo (map keys come from var.app_repos, so
# the count is known at plan). app_repos is loaded from bootstrap.auto.tfvars.
run "wires_one_deploy_role_per_repo" {
  command = plan

  assert {
    condition     = length(output.ci_deploy_role_arns) == length(var.app_repos)
    error_message = "should wire one Bitbucket OIDC deploy role per app repo."
  }
}
