# Bitbucket OIDC inputs for module.ci_oidc. These are NOT secrets (identifiers
# only — security comes from the signed OIDC token), so they're committed as
# defaults read from the account's existing OIDC roles. Override via
# terraform.tfvars only if they change. (`owner` is declared in providers.tf.)

variable "bitbucket_workspace_uuid" {
  type        = string
  default     = "6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"
  description = "Bitbucket academytools workspace UUID."
}

variable "bitbucket_oidc_issuer" {
  type        = string
  default     = "https://api.bitbucket.org/2.0/workspaces/academytools/pipelines-config/identity/oidc"
  description = "Bitbucket OIDC issuer for the academytools workspace (provider already registered)."
}

variable "bitbucket_oidc_audience" {
  type        = string
  default     = "ari:cloud:bitbucket::workspace/6d288f12-5a2f-4c25-8dbb-f612c90ee6e1"
  description = "OIDC audience (aud) Bitbucket presents for the workspace."
}

variable "infra_repo_uuid" {
  type        = string
  default     = "{1f3b2eda-0d3f-4e19-9f69-4a6d9e3d939b}"
  description = "Bitbucket UUID (curly-brace form) of the procal-infra repo; pins the plan/apply role trust."
}

variable "infra_apply_env_uuid" {
  type        = string
  default     = ""
  description = "Optional Bitbucket deployment-environment UUID to gate the apply role. Empty = repo-scoped. Create a 'production' deployment environment in the repo and set its UUID here to keep PR-branch pipelines from assuming apply."
}

variable "app_repos" {
  type = map(string)
  default = {
    maps  = "{ebe3427a-fe3b-4610-b080-10559f0de93a}"
    dora  = "{d0086a05-2a9d-4662-aadf-c9f3d5822746}"
    boots = "{54ce1614-15cc-47fa-8bde-c6246744d68a}"
  }
  description = "Per-app deploy roles: app name -> its Bitbucket repo UUID (curly-brace form). Each role's trust pins sub to {repo}:* so only that app's pipeline can assume it. Empty value = trust any workspace repo (loose)."
}
