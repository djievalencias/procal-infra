locals {
  prefix = "group5-procal-${var.env}"
}

resource "aws_sqs_queue" "dlq" {
  name = "${local.prefix}-boots-notifications-dlq"
  tags = merge(var.tags, {
    Name = "${local.prefix}-boots-notifications-dlq"
  })
}

resource "aws_sqs_queue" "main" {
  name = "${local.prefix}-boots-notifications"

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = var.max_receive_count
  })

  tags = merge(var.tags, {
    Name = "${local.prefix}-boots-notifications"
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "dlq" {
  queue_url = aws_sqs_queue.dlq.id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.main.arn]
  })
}

resource "aws_sns_topic" "domain_events" {
  name = "${local.prefix}-domain-events"

  tags = merge(var.tags, {
    Name = "${local.prefix}-domain-events"
  })
}