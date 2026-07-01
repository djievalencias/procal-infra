resource "aws_secretsmanager_secret" "this" {
  for_each                = var.secrets
  name                    = "${var.name_prefix}-${each.key}-sm"
  recovery_window_in_days = each.value.recovery_window_in_days
  description             = each.value.description
  tags = merge(var.tags, {
    Name = "${var.name_prefix}-${each.key}-sm"
  })
}

resource "aws_iam_policy" "secret_read" {
  for_each    = var.secrets
  name        = "${var.name_prefix}-${each.key}-secret-read"
  description = "Read the ${each.key} secret."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret"
        ]
        Resource = aws_secretsmanager_secret.this[each.key].arn
      }
    ]
  })
  tags = merge(var.tags, {
    Name = "${var.name_prefix}-${each.key}-secret-read"
  })
}