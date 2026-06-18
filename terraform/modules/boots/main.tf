# modules/boots — the boots email-worker Lambda, PROVISIONED by Terraform.
#
# Split ownership: Terraform owns the function's EXISTENCE + CONFIG (runtime,
# role, env, memory, SQS trigger); the boots-learner-5 pipeline owns the CODE,
# pushed via `aws lambda update-function-code`. The function is created with a
# committed PLACEHOLDER zip, and `lifecycle.ignore_changes` on the code attrs
# means `terraform apply` never reverts the pipeline's deploys.
#
# Per-env: group5-procal-<env>-boots, triggered by that env's SQS queue.
# Non-VPC (needs public SMTP egress); no DB (messages are self-contained).

data "aws_caller_identity" "current" {}

locals {
  name         = "group5-procal-${var.env}-boots"
  tags         = merge(var.tags, { Project = "procal", Service = "boots", ManagedBy = "terraform" })
  boundary_arn = var.permissions_boundary_name == "" ? null : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.permissions_boundary_name}"
}

# --- execution role (assumed by Lambda) ---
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

# Customer-managed (AWS-managed attaches are denied on the Learners account).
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
  statement {
    sid       = "ReadSmtpSecret"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [var.smtp_secret_arn]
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

# --- the function (placeholder code; pipeline owns the real code) ---
resource "aws_lambda_function" "boots" {
  function_name = local.name
  role          = aws_iam_role.exec.arn
  runtime       = "provided.al2023" # Go custom runtime
  handler       = "bootstrap"
  architectures = ["x86_64"]
  memory_size   = 256
  timeout       = 30

  # Placeholder package — just enough to create a valid function. The
  # boots-learner-5 pipeline replaces it on its first `update-function-code`.
  filename         = "${path.module}/placeholder/boots-placeholder.zip"
  source_code_hash = filebase64sha256("${path.module}/placeholder/boots-placeholder.zip")

  environment {
    variables = {
      SMTP_FROM_ADDRESS = var.smtp_from
      SMTP_SECRET_ARN   = var.smtp_secret_arn
      # NB: never set AWS_REGION (reserved by the Lambda runtime).
    }
  }

  tags = local.tags

  lifecycle {
    # The pipeline pushes real code via `aws lambda update-function-code`; don't
    # let `terraform apply` revert it back to the placeholder.
    ignore_changes = [filename, source_code_hash]
  }
}

# --- SQS trigger ---
resource "aws_lambda_event_source_mapping" "sqs" {
  event_source_arn                   = var.queue_arn
  function_name                      = aws_lambda_function.boots.arn
  batch_size                         = var.batch_size
  maximum_batching_window_in_seconds = 0
  function_response_types            = ["ReportBatchItemFailures"]
}
