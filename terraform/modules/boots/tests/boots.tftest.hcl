# Unit tests for the boots module — plan-only, fully mocked AWS provider.
# Run from modules/boots/:  terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = jsonencode({ Version = "2012-10-17", Statement = [] }) }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "092201262369" }
  }
}

variables {
  env             = "staging"
  queue_arn       = "arn:aws:sqs:ap-southeast-3:092201262369:group5-procal-staging-boots-notifications"
  smtp_secret_arn = "arn:aws:secretsmanager:ap-southeast-3:092201262369:secret:group5-procal-staging-smtp-AbCdEf"
}

run "function_shape" {
  command = plan

  assert {
    condition     = aws_lambda_function.boots.function_name == "group5-procal-staging-boots"
    error_message = "function name must be group5-procal-<env>-boots."
  }
  assert {
    condition     = aws_lambda_function.boots.runtime == "provided.al2023"
    error_message = "boots runs the Go custom runtime."
  }
  assert {
    condition     = aws_lambda_function.boots.handler == "bootstrap"
    error_message = "custom-runtime handler must be 'bootstrap'."
  }
  assert {
    condition     = contains(tolist(aws_lambda_function.boots.architectures), "x86_64")
    error_message = "must be x86_64 (not arm64)."
  }
}

run "trigger_and_role" {
  command = plan

  assert {
    condition     = aws_lambda_event_source_mapping.sqs.event_source_arn == var.queue_arn
    error_message = "event source mapping must point at this env's queue."
  }
  assert {
    condition     = contains(tolist(aws_lambda_event_source_mapping.sqs.function_response_types), "ReportBatchItemFailures")
    error_message = "ESM must use partial-batch-failure reporting."
  }
  assert {
    condition     = endswith(aws_iam_role.exec.permissions_boundary, ":policy/LearnerRoleBoundary-Ch1")
    error_message = "exec role MUST carry the LearnerRoleBoundary-Ch1 boundary."
  }
}
