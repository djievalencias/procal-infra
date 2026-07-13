variable "bitbucket_workspace_uuid" {
  description = "Bitbucket workspace UUID (kept for reference/tagging)."
  type        = string
  default     = ""
}

variable "bitbucket_oidc_issuer" {
  description = "Bitbucket OIDC issuer URL for the workspace (provider already registered; referenced by constructed ARN)."
  type        = string
}

variable "bitbucket_oidc_audience" {
  description = "OIDC audience (aud) Bitbucket presents (ari:cloud:bitbucket::workspace/<uuid>)."
  type        = string
}

variable "app_repos" {
  description = "Per-app-repo deploy role definitions: app name -> Bitbucket repo UUID (curly-brace form). Empty value = trust any repo in the workspace."
  type        = map(string)
  default = {
    maps  = ""
    dora  = ""
    boots = ""
  }
}

variable "runner_trust_role_arns" {
  description = "Extra IAM role ARNs (e.g. the in-VPC Gitea Actions runner's instance role) allowed to sts:AssumeRole into every app deploy role. Gitea Actions has no OIDC id-token facility, so its deploy lanes authenticate instance-profile -> AssumeRole instead of web identity. Empty = Bitbucket OIDC only."
  type        = list(string)
  default     = []
}

variable "permissions_boundary_name" {
  description = "IAM permissions-boundary NAME on every deploy role. Learners account MANDATES LearnerRoleBoundary-Ch1. \"\" to disable."
  type        = string
  default     = "LearnerRoleBoundary-Ch1"
}

variable "tags" {
  description = "Base tags."
  type        = map(string)
  default     = {}
}
