# Integration Tests

## What they are

Integration tests use the **real AWS provider** (`command = apply`) to create, assert against, and auto-destroy actual cloud resources. They complement the mocked unit tests, which run offline against a mock provider — mocks cannot verify that account-level controls (like the `LearnerRoleBoundary-Ch1` enforcement) allow or deny a given configuration.

## Why they are separate

The default `terraform test` command (no `-test-directory` flag) picks up only `tests/*.tftest.hcl` — it does **not** recurse into subdirectories. Integration tests live in `tests/integration/` so the offline CI unit-test loop (which runs `terraform -chdir=<module> test` without flags) never touches them. Integration tests require real AWS credentials and create real billable resources.

## Run commands

Integration tests must be run manually (or on a scheduled pipeline) by someone with AWS credentials:

```bash
export AWS_REGION=ap-southeast-3
export AWS_PROFILE=092201262369_AWS-Learners-Permission

# s3
terraform -chdir=terraform/modules/s3 test -test-directory=tests/integration

# sns-sqs
terraform -chdir=terraform/modules/sns-sqs test -test-directory=tests/integration

# instance-iam
terraform -chdir=terraform/modules/instance-iam test -test-directory=tests/integration
```

`terraform test` auto-destroys resources on teardown. If a run crashes before teardown, leftover resources may remain and the next run may fail with a name collision (especially for the S3 bucket, which requires a globally unique name). In that case:

1. Delete the orphaned resource(s) manually in the AWS console or via the CLI.
2. Re-run the integration test.

## What each test proves

| Module | What it proves |
|---|---|
| `s3` | Bucket really created; versioning == Enabled; SSE AES256 + bucket_key_enabled; all 4 public-access-block flags true |
| `sns-sqs` | SNS topic created (ARN non-empty); main SQS queue + DLQ created; main queue redrive_policy references the DLQ ARN |
| `instance-iam` | IAM role + instance profile created; role carries the `LearnerRoleBoundary-Ch1` permissions boundary (verifies the account permits boundary-carrying role creation — mocks cannot) |
