variable "owner" {
  type        = string
  default     = "Dedrick"
  description = "Resource Owner tag — one of: Sherly | Valencia | Dedrick."
}

variable "vpc_id" {
  type        = string
  default     = "vpc-0a88d76ecbe3bd0ac"
  description = "Shared learner VPC to reference (NOT create)."
}

variable "nat_gateway_id" {
  type        = string
  default     = "nat-043adccf5f5b83237"
  description = "Shared NAT gateway used by the private route tables (referenced, not created)."
}

variable "staging_vpn_cidr" {
  type        = string
  default     = "172.31.235.191/32"
  description = "OpenVPN client source allowed into staging + SSH on both envs."
}

variable "name_prefix" {
  type    = string
  default = "group5-procal"
}