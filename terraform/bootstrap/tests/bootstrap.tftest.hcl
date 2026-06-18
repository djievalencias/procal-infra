# Unit tests for the state-bucket bootstrap — plan-only, fully mocked AWS.
# No real AWS calls / credentials. Run from bootstrap/:
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  # bootstrap now plans module.ci_oidc (IAM); give the mock valid-shaped values so
  # the IAM policy-JSON + account-id validators pass under a fully-mocked provider.
  mock_data "aws_iam_policy_document" {
    defaults = { json = jsonencode({ Version = "2012-10-17", Statement = [] }) }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "092201262369" }
  }
}

run "state_bucket_is_hardened" {
  command = plan

  assert {
    condition     = aws_s3_bucket.tfstate.bucket == "group5-procal-tfbucket"
    error_message = "State bucket name must be group5-procal-tfbucket."
  }
  assert {
    # versioning_configuration is a list; rule/apply_* below are sets — use one().
    condition     = one(aws_s3_bucket_versioning.tfstate.versioning_configuration).status == "Enabled"
    error_message = "State bucket versioning must be Enabled (state history is the recovery story)."
  }
  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.tfstate.rule).apply_server_side_encryption_by_default).sse_algorithm == "aws:kms"
    error_message = "State bucket must be SSE-KMS encrypted."
  }
  assert {
    condition = (
      aws_s3_bucket_public_access_block.tfstate.block_public_acls &&
      aws_s3_bucket_public_access_block.tfstate.block_public_policy &&
      aws_s3_bucket_public_access_block.tfstate.ignore_public_acls &&
      aws_s3_bucket_public_access_block.tfstate.restrict_public_buckets
    )
    error_message = "State bucket must block all four public-access vectors."
  }
}
