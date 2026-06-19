resource "aws_iam_policy" "sqs_send" {
  name        = "${local.name_prefix}-sqs-send-policy"
  description = "Publish domain events to the ${local.env} SQS queue (dora)."
  tags        = { Name = "${local.name_prefix}-sqs-send-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "SqsSend"
      Effect   = "Allow"
      Action   = ["sqs:SendMessage", "sqs:GetQueueUrl", "sqs:GetQueueAttributes"]
      Resource = module.events.queue_arns["boots-notifications"]
    }]
  })
}

resource "aws_iam_policy" "sqs_consume" {
  name        = "${local.name_prefix}-sqs-consume-policy"
  description = "Consume domain events from the ${local.env} SQS queue (boots)."
  tags        = { Name = "${local.name_prefix}-sqs-consume-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "SqsConsume"
      Effect   = "Allow"
      Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes", "sqs:GetQueueUrl"]
      Resource = module.events.queue_arns["boots-notifications"]
    }]
  })
}

module "iam_maps" {
  source      = "../../modules/instance-iam"
  name_prefix = local.name_prefix
  service     = "maps"
  policy_arns = [
    local.s.ssm_access_policy_arn,
    local.s.s3_read_policy_arns["maps"],
  ]
}

module "iam_dora" {
  source      = "../../modules/instance-iam"
  name_prefix = local.name_prefix
  service     = "dora"
  policy_arns = [
    local.s.ssm_access_policy_arn,
    local.s.s3_read_policy_arns["dora"],
    module.secrets.read_policy_arns["dora"],
    aws_iam_policy.sqs_send.arn,
  ]
}

module "iam_boots" {
  source      = "../../modules/instance-iam"
  name_prefix = local.name_prefix
  service     = "boots"
  policy_arns = [
    local.s.ssm_access_policy_arn,
    local.s.s3_read_policy_arns["boots"],
    aws_iam_policy.sqs_consume.arn,
  ]
}