resource "aws_sqs_queue" "dlq" {
  for_each = var.queues
  name     = "${var.name_prefix}-${each.key}-dlq"
  tags = merge(var.tags, {
    Name = "${var.name_prefix}-${each.key}-dlq"
  })
}

resource "aws_sqs_queue" "main" {
  for_each = var.queues
  name     = "${var.name_prefix}-${each.key}"

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq[each.key].arn
    maxReceiveCount     = each.value.max_receive_count
  })

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-${each.key}"
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "dlq" {
  for_each  = var.queues
  queue_url = aws_sqs_queue.dlq[each.key].id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.main[each.key].arn]
  })
}

resource "aws_sns_topic" "domain_events" {
  name = "${var.name_prefix}-domain-events"

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-domain-events"
  })
}