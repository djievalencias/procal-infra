resource "aws_secretsmanager_secret" "runner_registration" {
  name                    = "group5-procal-runner-registration-sm"
  description             = "Bitbucket repo-runner start commands (procalvpc box) — value is operator-managed, never in TF state."
  recovery_window_in_days = 0
  tags = {
    Name = "group5-procal-runner-registration-sm"
  }
}

output "runner_registration_secret_arn" {
  value       = aws_secretsmanager_secret.runner_registration.arn
  description = "Container for the procalvpc runner registrations (value operator-managed)."
}

resource "aws_secretsmanager_secret" "gitea" {
  name                    = "group5-procal-gitea-sm"
  description             = "Gitea tokens: act_runner registration (gitea-runner box) + Bitbucket mirror pull — value is operator-managed, never in TF state."
  recovery_window_in_days = 0
  tags = {
    Name = "group5-procal-gitea-sm"
  }
}

output "gitea_secret_arn" {
  value       = aws_secretsmanager_secret.gitea.arn
  description = "Container for the Gitea Actions runner registrations (value operator-managed)."
}
