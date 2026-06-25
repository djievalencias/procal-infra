variable "vpc_cidr" {
  description = "CIDR for the procal VPC (self-owned, not the shared learner VPC)."
  type        = string
  default     = "10.20.0.0/16"
}

variable "staging_vpn_cidr" {
  description = "OpenVPN client CIDR allowed to reach staging (and SSH on both envs)."
  type        = string
  default     = "10.8.0.0/24"

  validation {
    condition     = can(cidrhost(var.staging_vpn_cidr, 0))
    error_message = "staging_vpn_cidr must be a valid CIDR (e.g. 10.8.0.0/24)."
  }
}

variable "atlantis_bitbucket_ip_cidrs" {
  description = "Bitbucket webhook source IP CIDRs allowed inbound on the Atlantis ALB (443). Empty = no inbound (ALB unreachable until set)."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Base tags applied to all network resources."
  type        = map(string)
  default     = {}
}
