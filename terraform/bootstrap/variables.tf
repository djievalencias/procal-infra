# Bitbucket OIDC inputs for module.ci_oidc (deploy roles only). Non-secret
# identifiers, committed as defaults. (`owner` is declared in providers.tf.)
#
# The infra plan/apply roles were RETIRED — the infra pipeline uses the mentor's
# learner-atlantis-role (no boundary + route53) — so infra_repo_uuid /
# infra_apply_env_uuid are no longer needed here.

variable "bitbucket_workspace_uuid" {
  type        = string
  default     = "6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"
  description = "Bitbucket academytools workspace UUID."
}

variable "bitbucket_oidc_issuer" {
  type        = string
  default     = "https://api.bitbucket.org/2.0/workspaces/academytools/pipelines-config/identity/oidc"
  description = "Bitbucket OIDC issuer for the academytools workspace."
}

variable "bitbucket_oidc_audience" {
  type        = string
  default     = "ari:cloud:bitbucket::workspace/6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"
  description = "OIDC audience (aud) Bitbucket presents for the workspace."
}

variable "app_repos" {
  type = map(string)
  default = {
    maps  = "{ebe3427a-fe3b-4610-b080-10559f0de93a}"
    dora  = "{d0086a05-2a9d-4662-aadf-c9f3d5822746}"
    boots = "{54ce1614-15cc-47fa-8bde-c6246744d68a}"
  }
  description = "Per-app deploy roles: app name -> its Bitbucket repo UUID. Pins each role's sub to {repo}:*."
}
