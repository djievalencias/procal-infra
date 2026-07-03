variable "owner" {
  type        = string
  default     = "Dedrick"
  description = "Resource Owner tag — one of: Sherly | Valencia | Dedrick."
}

variable "vpc_cidr" {
  type        = string
  default     = "10.20.0.0/16"
  description = "CIDR for the self-owned procal VPC."
}

variable "staging_vpn_cidr" {
  type        = string
  default     = "10.8.0.0/24"
  description = "OpenVPN client CIDR allowed into staging + SSH on both envs."

  validation {
    condition     = can(cidrhost(var.staging_vpn_cidr, 0))
    error_message = "staging_vpn_cidr must be a valid CIDR (e.g. 10.8.0.0/24)."
  }
}

variable "name_prefix" {
  type    = string
  default = "group5-procal"
}

variable "openvpn_instance_type" {
  type        = string
  default     = "t3.micro"
  description = "Instance type for the OpenVPN."
}

variable "openvpn_key_name" {
  type        = string
  default     = null
  description = "Optional EC2 key pair for the OpenVPN. Null = SSM-only access."
}

variable "atlantis_instance_profile_name" {
  type        = string
  description = "Name of the existing (mentor-owned) instance profile for learner-atlantis-role, attached directly to the Atlantis EC2. Set in tfvars."
}

variable "atlantis_instance_type" {
  type        = string
  description = "Instance type for the Atlantis server."
}

variable "atlantis_version" {
  type        = string
  description = "Atlantis release version installed by the bootstrap user_data."
}

variable "atlantis_hostname" {
  type        = string
  description = "Public hostname for the Atlantis ALB (Bitbucket must resolve + reach it)."
}

variable "atlantis_bitbucket_ip_cidrs" {
  type        = list(string)
  default     = []
  description = "Bitbucket's published webhook source IP CIDRs — the ONLY sources allowed inbound (443) on the public Atlantis EC2 SG. Normally auto-filled from Atlassian's IP-ranges feed; set this only to override. Empty + no feed = no inbound allowed (instance built but unreachable)."
}

variable "atlantis_bitbucket_user" {
  type        = string
  description = "Bitbucket username Atlantis authenticates as (atlantis server --bitbucket-user)"
}

variable "atlantis_bitbucket_api_user" {
  type        = string
  description = "Bitbucket API username Atlantis authenticates as (atlantis server --bitbucket-api-user)"
}

variable "atlantis_repo_allowlist" {
  type        = string
  description = "Repos Atlantis operates on (atlantis server --repo-allowlist)."
}

variable "sonarqube_data_volume_size" {
  type        = number
  default     = 20
  description = "Size (GiB) of the persistent EBS data volume for SonarQube."
}