# Operator secrets that must SURVIVE shared/env destroys — bootstrap is the
# repo's "outlives everything" layer (local state, run-once), same rationale as
# the state/artifacts buckets and the OIDC deploy roles.

# Bitbucket self-hosted runner registrations: JSON of UI-issued start commands,
# keyed by repo ({"dora": "./start.sh --accountUuid ...", "maps": ..., "boots": ...}).
# Terraform owns the CONTAINER only — the value is put once by an operator
# (aws secretsmanager put-secret-value) after registering each runner, and the
# bitbucket_runner ansible role renders wrappers from it so a rebuilt runner box
# self-revives (same UUIDs+OAuth = Bitbucket flips the runner back ONLINE).
resource "aws_secretsmanager_secret" "runner_registration" {
  name        = "group5-procal-runner-registration-sm"
  description = "Bitbucket repo-runner start commands (procalvpc box) — value is operator-managed, never in TF state."
  # Immediate delete on destroy: it's a revivable credentials cache, not data.
  recovery_window_in_days = 0
  tags = {
    Name = "group5-procal-runner-registration-sm"
  }
}

output "runner_registration_secret_arn" {
  value       = aws_secretsmanager_secret.runner_registration.arn
  description = "Container for the procalvpc runner registrations (value operator-managed)."
}
