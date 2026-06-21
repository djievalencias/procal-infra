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
}

variable "name_prefix" {
  type    = string
  default = "group5-procal"
}

variable "openvpn_instance_type" {
  type        = string
  default     = "t3.micro"
  description = "Instance type for the OpenVPN box."
}

variable "openvpn_key_name" {
  type        = string
  default     = null
  description = "Optional EC2 key pair for the OpenVPN box. Null = SSM-only access."
}