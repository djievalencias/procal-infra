# The boots email-worker Lambda.
#
# Terraform owns the function's existence and config; the boots-learner-5 pipeline
# owns the code via update-function-code. The function ships with a placeholder zip
# and lifecycle.ignore_changes keeps apply from reverting the pipeline's deploys.
# One per env, triggered by that env's SQS queue. Not in the VPC. Sending is
# the SES v2 API authenticated by this exec role — there are NO SMTP
# credentials anywhere (the app's config.go: "no SMTP credential to fetch").

data "aws_caller_identity" "current" {}

locals {
  name         = "group5-procal-${var.env}-boots"
  tags         = merge(var.tags, { Service = "boots", ManagedBy = "terraform" })
  boundary_arn = var.permissions_boundary_name == "" ? null : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.permissions_boundary_name}"
}

# execution role
data "aws_iam_policy_document" "assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "exec" {
  name                 = "${local.name}-exec"
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  permissions_boundary = local.boundary_arn
  tags                 = local.tags
}

# Customer-managed (AWS-managed attaches are denied here).
data "aws_iam_policy_document" "exec" {
  statement {
    sid       = "Logs"
    effect    = "Allow"
    actions   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:aws:logs:*:${data.aws_caller_identity.current.account_id}:log-group:/aws/lambda/${local.name}:*"]
  }
  statement {
    sid       = "ConsumeQueue"
    effect    = "Allow"
    actions   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
    resources = [var.queue_arn]
  }
  statement {
    sid       = "SendEmail"
    effect    = "Allow"
    actions   = ["ses:SendEmail", "ses:SendRawEmail"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "exec" {
  name   = "${local.name}-exec-policy"
  policy = data.aws_iam_policy_document.exec.json
  tags   = local.tags
}

resource "aws_iam_role_policy_attachment" "exec" {
  role       = aws_iam_role.exec.name
  policy_arn = aws_iam_policy.exec.arn
}

# the function (placeholder code; pipeline owns the real code)
resource "aws_lambda_function" "boots" {
  function_name = local.name
  role          = aws_iam_role.exec.arn
  runtime       = "provided.al2023" # Go custom runtime
  handler       = "bootstrap"
  architectures = ["x86_64"]
  memory_size   = 256
  timeout       = 30

  # Placeholder zip; the pipeline replaces it via update-function-code.
  filename         = "${path.module}/placeholder/boots-placeholder.zip"
  source_code_hash = filebase64sha256("${path.module}/placeholder/boots-placeholder.zip")

  environment {
    variables = {
      APP_ENV           = var.env
      SMTP_FROM_ADDRESS = var.smtp_from
      SMTP_FROM_NAME    = var.smtp_from_name
      MAPS_URL          = var.maps_url # approval-email deep-link base
      # Never set AWS_REGION (reserved by the Lambda runtime).
    }
  }

  tags = local.tags

  lifecycle {
    # Don't let apply revert the pipeline's code back to the placeholder.
    ignore_changes = [filename, source_code_hash]
  }
}

# SQS trigger
resource "aws_lambda_event_source_mapping" "sqs" {
  event_source_arn                   = var.queue_arn
  function_name                      = aws_lambda_function.boots.arn
  batch_size                         = var.batch_size
  maximum_batching_window_in_seconds = 0
  function_response_types            = ["ReportBatchItemFailures"]
}
