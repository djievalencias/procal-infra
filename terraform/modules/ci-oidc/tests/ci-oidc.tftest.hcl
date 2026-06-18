# Unit tests for the ci-oidc module — plan-only, fully mocked AWS provider.
# Run from modules/ci-oidc/:  terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = jsonencode({ Version = "2012-10-17", Statement = [] }) }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "092201262369" }
  }
}

variables {
  bitbucket_oidc_issuer   = "https://api.bitbucket.org/2.0/workspaces/academytools/pipelines-config/identity/oidc"
  bitbucket_oidc_audience = "ari:cloud:bitbucket::workspace/6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"
}

# One deploy role per app, named per convention + carrying the boundary.
run "deploy_roles_per_app" {
  command = plan

  assert {
    condition     = aws_iam_role.app_deploy["maps"].name == "group5-procal-deploy-maps-role"
    error_message = "maps deploy role name drifted."
  }
  assert {
    condition     = aws_iam_role.app_deploy["boots"].name == "group5-procal-deploy-boots-role"
    error_message = "boots deploy role name drifted."
  }
  assert {
    condition     = endswith(aws_iam_role.app_deploy["dora"].permissions_boundary, ":policy/LearnerRoleBoundary-Ch1")
    error_message = "deploy roles MUST carry the LearnerRoleBoundary-Ch1 boundary."
  }
}

run "artifacts_bucket_name" {
  command = plan

  assert {
    condition     = aws_s3_bucket.artifacts.bucket == "group5-procal-artifacts"
    error_message = "artifacts bucket name drifted."
  }
}
