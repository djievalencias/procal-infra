resource "aws_secretsmanager_secret" "dora" {
  name        = "group5-procal-${var.env}-dora-sm"
  description = "Secrets for Dora's application in ${var.env} environment."
  tags = merge(var.tags, {
    Name = "group5-procal-${var.env}-dora-sm"
  })
}

resource "aws_iam_policy" "dora_secret_read" {
  name        = "group5-procal-${var.env}-dora-secret-read"
  description = "Policy granting access to Dora's secrets in ${var.env} environment."

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret"
        ]
        Resource = aws_secretsmanager_secret.dora.arn
      }
    ]
  })
  tags = merge(var.tags, {
    Name = "group5-procal-${var.env}-dora-secret-read"
  })
}