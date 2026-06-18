variable "bitbucket_workspace_uuid" {
  description = "Bitbucket workspace UUID (used in the OIDC audience)."
  type        = string
}

variable "bitbucket_oidc_issuer" {
  description = "Bitbucket OIDC issuer URL for the workspace (provider already registered; referenced by constructed ARN)."
  type        = string
  # e.g. https://api.bitbucket.org/2.0/workspaces/<workspace>/pipelines-config/identity/oidc
}

variable "bitbucket_oidc_audience" {
  description = "OIDC audience (aud) Bitbucket presents (ari:cloud:bitbucket::workspace/<uuid>)."
  type        = string
}

variable "infra_repo_uuid" {
  description = "Bitbucket UUID of the procal-infra repository (curly-brace form), trusted for the plan/apply roles."
  type        = string
}

variable "infra_apply_env_uuid" {
  description = "Optional Bitbucket deployment-environment UUID to pin the apply role (sub becomes {repo}:{env}:*). Empty = repo-scoped ({repo}:*). Bitbucket OIDC sub carries no branch, so use a deployment environment to gate apply."
  type        = string
  default     = ""
}

variable "app_repos" {
  description = "Per-app-repo deploy role definitions: app name -> Bitbucket repo UUID (curly-brace form). Empty value = trust any repo in the workspace (loose placeholder)."
  type        = map(string)
  default = {
    maps  = ""
    dora  = ""
    boots = ""
  }
}

variable "permissions_boundary_name" {
  description = "IAM permissions-boundary policy NAME attached to every role. The Learners account MANDATES LearnerRoleBoundary-Ch1 (CreateRole is denied without it). Set \"\" to disable on accounts that don't require a boundary."
  type        = string
  default     = "LearnerRoleBoundary-Ch1"
}

variable "tags" {
  description = "Base tags."
  type        = map(string)
  default     = {}
}
