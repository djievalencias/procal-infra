# Bitbucket OIDC inputs for module.ci_oidc (deploy roles only). Non-secret
# identifiers, supplied via the committed bootstrap.auto.tfvars (not defaults), so
# the account/workspace-specific config sits in one visible place. (`owner` is in
# providers.tf.)
#
# The infra plan/apply roles were RETIRED — the infra pipeline uses the mentor's
# learner-atlantis-role (no boundary + route53) — so infra_repo_uuid /
# infra_apply_env_uuid are no longer needed here.

variable "bitbucket_workspace_uuid" {
  type        = string
  description = "Bitbucket academytools workspace UUID."
}

variable "bitbucket_oidc_issuer" {
  type        = string
  description = "Bitbucket OIDC issuer for the academytools workspace."
}

variable "bitbucket_oidc_audience" {
  type        = string
  description = "OIDC audience (aud) Bitbucket presents for the workspace."
}

variable "app_repos" {
  type        = map(string)
  description = "Per-app deploy roles: app name -> its Bitbucket repo UUID. Pins each role's sub to {repo}:*."
}

variable "name_prefix" {
  type        = string
  description = "Prefix for all resource names (e.g. group5-procal)."
}

variable "atlantis_secrets" {
  type = map(object({
    description = optional(string, "Managed app credentials.")
  }))
  description = "App secrets to create, keyed by service name set in terraform.tfvars."
}
