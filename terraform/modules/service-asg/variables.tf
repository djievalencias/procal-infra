# Inputs for a prod service tier: launch template + ASG + target group + scaling.
# Generic across maps/dora — the caller passes service-specific values.

variable "name_prefix" {
  description = "Env-scoped prefix, e.g. group5-procal-prod."
  type        = string
}

variable "service" {
  description = "Service codename — drives names: <name_prefix>-<service>-{lt,asg,tg}."
  type        = string
}

variable "vpc_id" {
  description = "VPC id (the target group is created in this VPC)."
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets the ASG launches instances into (both AZs for HA)."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security group IDs for the instances."
  type        = list(string)
}

variable "instance_profile_name" {
  description = "IAM instance profile (from modules/instance-iam)."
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

variable "app_port" {
  description = "Port the app listens on (target group + health check target)."
  type        = number
}

variable "health_check_path" {
  description = "HTTP path the target group health-checks."
  type        = string
  default     = "/health"
}

variable "min_size" {
  description = "ASG minimum instances."
  type        = number
  default     = 1
}

variable "desired_capacity" {
  description = "ASG desired instances."
  type        = number
  default     = 1
}

variable "max_size" {
  description = "ASG maximum instances."
  type        = number
  default     = 2
}

variable "cpu_target" {
  description = "Target average CPU% for the scaling policy."
  type        = number
  default     = 60
}

variable "user_data" {
  description = "cloud-init user_data (rendered by the caller). Optional."
  type        = string
  default     = null
}

variable "tags" {
  description = "Extra tags merged onto launched instances (propagated by the launch template). App callers set the lowercase inventory/SSM-targeting keys (project/service/env)."
  type        = map(string)
  default     = {}
}

variable "use_baked_ami" {
  description = "When true, launch from the self-owned group5-procal-app baked AMI (Packer); when false (default), fall back to the stock Ubuntu Jammy AMI so configs still plan before the first bake."
  type        = bool
  default     = false
}

variable "app_ami_id" {
  description = "Explicit AMI id override. When set (non-null), it wins over both use_baked_ami discovery and the stock-Ubuntu fallback."
  type        = string
  default     = null
}
