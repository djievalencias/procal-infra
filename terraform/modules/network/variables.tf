variable "vpc_id" {
  description = "ID of the shared learner VPC to reference (NOT create)."
  type        = string
  default     = "vpc-0a88d76ecbe3bd0ac"
}

variable "nat_gateway_id" {
  description = "ID of the shared NAT gateway used by the private route tables."
  type        = string
  default     = "nat-043adccf5f5b83237"
}

variable "staging_vpn_cidr" {
  description = "VPN client CIDR allowed to reach staging (and SSH on both envs)."
  type        = string
  default     = "172.31.235.191/32"
}

variable "tags" {
  description = "Base tags applied to all network resources."
  type        = map(string)
  default     = {}
}
