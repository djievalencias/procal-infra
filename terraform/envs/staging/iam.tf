resource "aws_iam_policy" "sqs_send" {
  name        = "${local.name_prefix}-sqs-send-policy"
  description = "Publish domain events to the ${var.env} SQS queue (dora)."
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
  description = "Consume domain events from the ${var.env} SQS queue (boots)."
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

# Per-app deploy IAM for the Ansible/Packer model: read the app's release
# tarballs from the artifacts bucket, and read+write the app's SSM params
# (the deploy pipeline / procal-boot.service read+overwrite current-sha).
resource "aws_iam_policy" "app_deploy" {
  for_each = toset(["maps", "dora"])

  name        = "${local.name_prefix}-${each.key}-deploy-policy"
  description = "Pull ${each.key} releases from the artifacts bucket and read its ${var.env} current-sha pointer."
  tags        = { Name = "${local.name_prefix}-${each.key}-deploy-policy" }

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ArtifactGet"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = "arn:aws:s3:::group5-procal-artifacts/${each.key}/*"
      },
      {
        Sid    = "SsmParams"
        Effect = "Allow"
        # Read-only: hosts converge toward the current-sha pointer but never
        # write it (ADR 0001) — the pointer's writers are the pipelines.
        Action   = ["ssm:GetParameter"]
        Resource = "arn:aws:ssm:ap-southeast-3:092201262369:parameter/group5-procal/${var.env}/${each.key}/*"
      },
    ]
  })
}

module "iam_maps" {
  source      = "../../modules/instance-iam"
  name_prefix = local.name_prefix
  service     = "maps"
  policy_arns = {
    ssm    = data.terraform_remote_state.shared.outputs.ssm_access_policy_arn
    s3     = data.terraform_remote_state.shared.outputs.s3_read_policy_arns["maps"]
    deploy = aws_iam_policy.app_deploy["maps"].arn
  }
}

module "iam_dora" {
  source      = "../../modules/instance-iam"
  name_prefix = local.name_prefix
  service     = "dora"
  policy_arns = {
    ssm    = data.terraform_remote_state.shared.outputs.ssm_access_policy_arn
    s3     = data.terraform_remote_state.shared.outputs.s3_read_policy_arns["dora"]
    secret = module.secrets.read_policy_arns["dora"]
    sqs    = aws_iam_policy.sqs_send.arn
    deploy = aws_iam_policy.app_deploy["dora"].arn
  }
}

module "iam_boots" {
  source      = "../../modules/instance-iam"
  name_prefix = local.name_prefix
  service     = "boots"
  policy_arns = {
    ssm = data.terraform_remote_state.shared.outputs.ssm_access_policy_arn
    s3  = data.terraform_remote_state.shared.outputs.s3_read_policy_arns["boots"]
    sqs = aws_iam_policy.sqs_consume.arn
  }
}