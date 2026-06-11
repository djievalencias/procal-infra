# modules/sns-sqs — the event backbone:
#   SNS topic procal-domain-events + a reusable queue+DLQ pair per consumer
#   (with redrive policy) + an SNS->SQS subscription for the subscribed ones.

locals {
  prefix = "group5-procal-${var.env}"
  tags = merge(var.tags, {
    Project     = "procal"
    Environment = var.env
    Service     = "messaging"
    ManagedBy   = "terraform"
  })
}

resource "aws_sns_topic" "domain_events" {
  name = "${local.prefix}-procal-domain-events"
  tags = local.tags
}

# ---------------------------------------------------------------------------
# Per-consumer queue + DLQ pair.
# ---------------------------------------------------------------------------
resource "aws_sqs_queue" "dlq" {
  for_each = var.queues
  name     = "${local.prefix}-${each.key}-dlq"
  tags     = merge(local.tags, { Name = "${local.prefix}-${each.key}-dlq" })
}

resource "aws_sqs_queue" "main" {
  for_each = var.queues
  name     = "${local.prefix}-${each.key}"

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq[each.key].arn
    maxReceiveCount     = each.value.max_receive_count
  })

  tags = merge(local.tags, { Name = "${local.prefix}-${each.key}" })
}

# Let the DLQ accept redriven messages only from its paired main queue.
resource "aws_sqs_queue_redrive_allow_policy" "dlq" {
  for_each  = var.queues
  queue_url = aws_sqs_queue.dlq[each.key].id

  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.main[each.key].arn]
  })
}

# ---------------------------------------------------------------------------
# SNS -> SQS for subscribed consumers, with a queue policy allowing SNS to send.
# ---------------------------------------------------------------------------
locals {
  subscribed = { for k, v in var.queues : k => v if v.subscribe }
}

data "aws_iam_policy_document" "sqs_from_sns" {
  for_each = local.subscribed

  statement {
    sid     = "AllowSNSDelivery"
    effect  = "Allow"
    actions = ["sqs:SendMessage"]

    principals {
      type        = "Service"
      identifiers = ["sns.amazonaws.com"]
    }

    resources = [aws_sqs_queue.main[each.key].arn]

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_sns_topic.domain_events.arn]
    }
  }
}

resource "aws_sqs_queue_policy" "from_sns" {
  for_each  = local.subscribed
  queue_url = aws_sqs_queue.main[each.key].id
  policy    = data.aws_iam_policy_document.sqs_from_sns[each.key].json
}

resource "aws_sns_topic_subscription" "to_sqs" {
  for_each = local.subscribed

  topic_arn            = aws_sns_topic.domain_events.arn
  protocol             = "sqs"
  endpoint             = aws_sqs_queue.main[each.key].arn
  raw_message_delivery = true
  filter_policy        = each.value.filter_policy
}
