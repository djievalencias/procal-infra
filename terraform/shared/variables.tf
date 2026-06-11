variable "public_zone_name" {
  description = "Public hosted zone domain (internet-facing)."
  type        = string
  default     = "procal.devopsinstitute.id"
}

variable "private_zone_name" {
  description = "Private hosted zone domain (in-VPC service discovery)."
  type        = string
  default     = "procal.internal"
}

# --- Bitbucket OIDC (passed through to modules/ci-oidc) ---
variable "bitbucket_workspace_uuid" {
  description = "Bitbucket workspace UUID."
  type        = string
}

variable "bitbucket_oidc_issuer" {
  description = "Bitbucket OIDC issuer URL for the workspace."
  type        = string
}

variable "bitbucket_oidc_audience" {
  description = "Bitbucket OIDC audience (aud)."
  type        = string
}

variable "bitbucket_oidc_thumbprints" {
  description = "TLS thumbprints for the Bitbucket OIDC issuer."
  type        = list(string)
}

variable "infra_repo_uuid" {
  description = "Bitbucket UUID of the procal-infra repository."
  type        = string
}

variable "app_repos" {
  description = "App repo name -> Bitbucket repo UUID, for placeholder deploy roles."
  type        = map(string)
  default = {
    dora  = ""
    maps  = ""
    boots = ""
  }
}

# --- Ops-tier ASG sizing (grafana, sonarqube: single instance, self-heal) ---
variable "ops_instance_type" {
  description = "Instance type for the ops-tier ASGs (grafana, sonarqube)."
  type        = string
  default     = "t3.large"
}
