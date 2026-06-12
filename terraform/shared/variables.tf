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

# --- Ops-tier instance sizing ---
variable "ops_instance_type" {
  description = "Instance type for the ops-tier instances (grafana, sonarqube)."
  type        = string
  default     = "t3.large"
}

variable "ci_runner_instance_type" {
  description = "Instance type for the in-VPC Bitbucket CI runner."
  type        = string
  default     = "t3.medium"
}

variable "sonarqube_data_volume_size" {
  description = "Size (GiB) of the SonarQube persistent EBS data volume."
  type        = number
  default     = 20
}
