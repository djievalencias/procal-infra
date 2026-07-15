# Inputs for a single EC2 instance. GENERIC: the caller passes everything that
# varies. The module bakes in only true invariants (AL2023 AMI via SSM, IMDSv2,
# encrypted root) and assembles the name as <name_prefix>-<service>-ec2.

variable "name_prefix" {
  description = "Env-scoped prefix, e.g. group5-procal-staging."
  type        = string
}

variable "service" {
  description = "Service codename — drives the name: <name_prefix>-<service>-ec2."
  type        = string
}

variable "subnet_id" {
  description = "Subnet to launch into (private, per the topology)."
  type        = string
}

variable "security_group_ids" {
  description = "Security group IDs to attach."
  type        = list(string)
}

variable "instance_profile_name" {
  description = "IAM instance profile (from modules/instance-iam) — grants SSM, etc."
  type        = string
}

variable "instance_type" {
  description = "Instance type. Account cap is t3.medium."
  type        = string
}

variable "key_name" {
  description = "EC2 keypair name"
  type        = string
  default     = null
}

variable "root_volume_size" {
  description = "Root EBS volume size in GiB."
  type        = number
}

variable "user_data" {
  description = "cloud-init user_data script (rendered by the caller). Optional."
  type        = string
  default     = null
}

variable "associate_public_ip_address" {
  type = bool
}

variable "source_dest_check" {
  description = "Disable only for instances that route traffic for other addresses (the OpenVPN box forwarding the client CIDR)."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Extra tags merged onto the instance. App callers set the lowercase inventory/SSM-targeting keys (project/service/env); other callers leave it empty (no-op)."
  type        = map(string)
  default     = {}
}