# Integration test for modules/sns-sqs — proves real SNS topic + SQS queue + DLQ creation and redrive wiring.
#
# Run (real AWS, creates+destroys):
#   AWS_REGION=ap-southeast-3 AWS_PROFILE=092201262369_AWS-Learners-Permission \
#     terraform -chdir=terraform/modules/sns-sqs test -test-directory=tests/integration

provider "aws" {}

variables {
  name_prefix = "group5-procal-inttest"
  queues = {
    "notifications" = {}
  }
  tags = {
    owner = "group5"
    env   = "inttest"
  }
}

run "topic_created" {
  command = apply

  assert {
    condition     = aws_sns_topic.domain_events.arn != ""
    error_message = "SNS topic ARN must be non-empty after apply."
  }

  assert {
    condition     = aws_sns_topic.domain_events.name == "group5-procal-inttest-domain-events"
    error_message = "SNS topic name must follow <name_prefix>-domain-events."
  }
}

run "queues_created" {
  command = apply

  assert {
    condition     = aws_sqs_queue.main["notifications"].url != ""
    error_message = "main queue URL must be non-empty after apply."
  }

  assert {
    condition     = aws_sqs_queue.dlq["notifications"].arn != ""
    error_message = "DLQ ARN must be non-empty after apply."
  }
}

run "redrive_wired_to_dlq" {
  command = apply

  assert {
    condition     = jsondecode(aws_sqs_queue.main["notifications"].redrive_policy).deadLetterTargetArn == aws_sqs_queue.dlq["notifications"].arn
    error_message = "main queue redrive_policy must reference the DLQ ARN."
  }

  assert {
    condition     = jsondecode(aws_sqs_queue.main["notifications"].redrive_policy).maxReceiveCount == 5
    error_message = "default maxReceiveCount must be 5."
  }
}
