mock_provider "aws" {}

variables {
  name_prefix = "group5-procal-staging"
  queues = {
    "boots-notifications" = {}
  }
}

run "naming_and_cardinality" {
  command = plan

  assert {
    condition     = aws_sqs_queue.main["boots-notifications"].name == "group5-procal-staging-boots-notifications"
    error_message = "main queue name should be <name_prefix>-<queue>."
  }
  assert {
    condition     = aws_sqs_queue.dlq["boots-notifications"].name == "group5-procal-staging-boots-notifications-dlq"
    error_message = "DLQ name should be <name_prefix>-<queue>-dlq."
  }
  assert {
    condition     = aws_sns_topic.domain_events.name == "group5-procal-staging-domain-events"
    error_message = "topic name should be <name_prefix>-domain-events."
  }
  assert {
    condition = (
      length(aws_sqs_queue.main) == length(var.queues) &&
      length(aws_sqs_queue.dlq) == length(var.queues) &&
      length(aws_sqs_queue_redrive_allow_policy.dlq) == length(var.queues)
    )
    error_message = "one main queue + one dlq + one redrive-allow-policy per queue entry."
  }
}

run "dlq_redrive_wiring" {
  command = apply

  assert {
    condition     = jsondecode(aws_sqs_queue.main["boots-notifications"].redrive_policy).deadLetterTargetArn == aws_sqs_queue.dlq["boots-notifications"].arn
    error_message = "main queue must dead-letter to its own DLQ."
  }
  assert {
    condition     = jsondecode(aws_sqs_queue.main["boots-notifications"].redrive_policy).maxReceiveCount == 5
    error_message = "maxReceiveCount should default to 5."
  }
}

run "max_receive_count_override" {
  command = apply

  variables {
    queues = {
      "boots-notifications" = { max_receive_count = 3 }
    }
  }

  assert {
    condition     = jsondecode(aws_sqs_queue.main["boots-notifications"].redrive_policy).maxReceiveCount == 3
    error_message = "maxReceiveCount must honor the per-queue input."
  }
}

run "redrive_allow_scoping" {
  command = apply

  assert {
    condition     = jsondecode(aws_sqs_queue_redrive_allow_policy.dlq["boots-notifications"].redrive_allow_policy).redrivePermission == "byQueue"
    error_message = "DLQ redrive permission must be scoped byQueue."
  }
  assert {
    condition     = jsondecode(aws_sqs_queue_redrive_allow_policy.dlq["boots-notifications"].redrive_allow_policy).sourceQueueArns == [aws_sqs_queue.main["boots-notifications"].arn]
    error_message = "only the matching main queue may target this DLQ."
  }
}
