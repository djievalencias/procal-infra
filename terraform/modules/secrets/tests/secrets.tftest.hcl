mock_provider "aws" {}

variables {
  name_prefix = "group5-procal-staging"
  secrets = {
    dora = {}
    maps = { description = "Maps creds" }
  }
}

run "naming_and_cardinality" {
  command = plan

  assert {
    condition     = length(aws_secretsmanager_secret.this) == length(var.secrets)
    error_message = "should create one secret per entry in var.secrets."
  }
  assert {
    condition     = aws_secretsmanager_secret.this["dora"].name == "group5-procal-staging-dora-sm"
    error_message = "secret name should be <name_prefix>-<service>-sm."
  }
  assert {
    condition     = length(aws_iam_policy.secret_read) == length(var.secrets)
    error_message = "should create one read policy per secret."
  }
  assert {
    condition     = aws_iam_policy.secret_read["dora"].name == "group5-procal-staging-dora-secret-read"
    error_message = "read policy name should be <name_prefix>-<service>-secret-read."
  }
}

run "description_default_and_override" {
  command = plan

  assert {
    condition     = aws_secretsmanager_secret.this["dora"].description == "Managed app credentials."
    error_message = "dora should use the module default description."
  }
  assert {
    condition     = aws_secretsmanager_secret.this["maps"].description == "Maps creds"
    error_message = "maps should use the overridden description."
  }
}

run "policy_is_scoped_and_readonly" {
  command = apply

  assert {
    condition     = jsondecode(aws_iam_policy.secret_read["dora"].policy).Statement[0].Resource == aws_secretsmanager_secret.this["dora"].arn
    error_message = "read policy should be scoped to its own secret ARN."
  }
  assert {
    condition     = jsondecode(aws_iam_policy.secret_read["dora"].policy).Statement[0].Action == ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    error_message = "read policy must grant only GetSecretValue and DescribeSecret (read-only)."
  }
}

run "outputs_one_per_secret" {
  command = apply

  assert {
    condition     = length(output.secret_arns) == length(var.secrets)
    error_message = "secret_arns must have one entry per secret."
  }
  assert {
    condition     = output.secret_arns["dora"] == aws_secretsmanager_secret.this["dora"].arn
    error_message = "secret_arns[dora] must equal the dora secret ARN."
  }
  assert {
    condition     = length(output.read_policy_arns) == length(var.secrets)
    error_message = "read_policy_arns must have one entry per secret."
  }
}