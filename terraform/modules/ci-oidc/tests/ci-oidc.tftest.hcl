# Unit tests for the ci-oidc module — plan-only, fully mocked AWS provider.
# No real AWS calls / credentials. Run from modules/ci-oidc/:
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  # The mock returns a non-JSON placeholder for aws_iam_policy_document.json and a
  # fake 8-char account id — both fail real IAM validators. Pin them to valid shapes.
  mock_data "aws_iam_policy_document" {
    defaults = { json = jsonencode({ Version = "2012-10-17", Statement = [] }) }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "092201262369" }
  }
}

variables {
  bitbucket_workspace_uuid = "6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"
  bitbucket_oidc_issuer    = "https://api.bitbucket.org/2.0/workspaces/academytools/pipelines-config/identity/oidc"
  bitbucket_oidc_audience  = "ari:cloud:bitbucket::workspace/6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"
  infra_repo_uuid          = "{1f3b2eda-0d3f-4e19-9f69-4a6d9e3d939b}"
}

# Infra roles are named per convention and carry the mandatory boundary.
run "infra_roles_named_and_bounded" {
  command = plan

  assert {
    condition     = aws_iam_role.plan.name == "group5-procal-infra-plan-role"
    error_message = "plan role name drifted."
  }
  assert {
    condition     = aws_iam_role.apply.name == "group5-procal-infra-apply-role"
    error_message = "apply role name drifted."
  }
  assert {
    condition     = endswith(aws_iam_role.apply.permissions_boundary, ":policy/LearnerRoleBoundary-Ch1")
    error_message = "apply role MUST carry the LearnerRoleBoundary-Ch1 boundary."
  }
  assert {
    condition     = endswith(aws_iam_role.plan.permissions_boundary, ":policy/LearnerRoleBoundary-Ch1")
    error_message = "plan role MUST carry the LearnerRoleBoundary-Ch1 boundary."
  }
}

# One deploy role per app, named per convention.
run "deploy_roles_per_app" {
  command = plan

  assert {
    condition     = aws_iam_role.app_deploy["maps"].name == "group5-procal-deploy-maps-role"
    error_message = "maps deploy role name drifted."
  }
  assert {
    condition     = aws_iam_role.app_deploy["dora"].name == "group5-procal-deploy-dora-role"
    error_message = "dora deploy role name drifted."
  }
  assert {
    condition     = aws_iam_role.app_deploy["boots"].name == "group5-procal-deploy-boots-role"
    error_message = "boots deploy role name drifted."
  }
}

# Artifacts bucket name is fixed (CI pushes to s3://group5-procal-artifacts/<svc>/...).
run "artifacts_bucket_name" {
  command = plan

  assert {
    condition     = aws_s3_bucket.artifacts.bucket == "group5-procal-artifacts"
    error_message = "artifacts bucket name drifted."
  }
}
