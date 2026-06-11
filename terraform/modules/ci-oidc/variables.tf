variable "bitbucket_workspace_uuid" {
  description = "Bitbucket workspace UUID (curly-brace form), used in the OIDC issuer/audience."
  type        = string
}

variable "bitbucket_oidc_issuer" {
  description = "Bitbucket OIDC issuer URL for the workspace."
  type        = string
  # e.g. https://api.bitbucket.org/2.0/workspaces/<workspace>/pipelines-config/identity/oidc
}

variable "bitbucket_oidc_audience" {
  description = "OIDC audience (aud) Bitbucket presents (ari:cloud:bitbucket::workspace/<uuid>)."
  type        = string
}

variable "bitbucket_oidc_thumbprints" {
  description = "TLS thumbprints for the Bitbucket OIDC issuer."
  type        = list(string)
}

variable "infra_repo_uuid" {
  description = "Bitbucket UUID of the procal-infra repository (curly-brace form), trusted for plan/apply roles."
  type        = string
}

variable "infra_apply_branch" {
  description = "Branch allowed to assume the apply role (sub condition), e.g. main."
  type        = string
  default     = "main"
}

variable "app_repos" {
  description = "Per-app-repo deploy role definitions: repo name -> Bitbucket repo UUID."
  type        = map(string)
  default = {
    dora  = ""
    maps  = ""
    boots = ""
  }
}

variable "permissions_boundary_name" {
  description = "IAM permissions-boundary policy NAME attached to every role this module creates. The Learners account MANDATES LearnerRoleBoundary-Ch1 (CreateRole is denied without it). Set to \"\" to disable on accounts that don't require a boundary."
  type        = string
  default     = "LearnerRoleBoundary-Ch1"
}

variable "tags" {
  description = "Base tags."
  type        = map(string)
  default     = {}
}
