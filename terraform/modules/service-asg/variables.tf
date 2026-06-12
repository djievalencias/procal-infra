variable "env" {
  description = "Environment name (staging | prod)."
  type        = string
}

variable "service" {
  description = "Service name (maps | dora | grafana | sonarqube)."
  type        = string
}

variable "vpc_id" {
  description = "VPC id the target group lives in."
  type        = string
}

variable "vpc_zone_identifier" {
  description = "Subnet ids the ASG launches instances into (private app subnets)."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security group ids attached to the launch template ENI."
  type        = list(string)
}

variable "instance_type" {
  description = "x86 instance type (e.g. t3.small)."
  type        = string
  default     = "t3.small"
}

# AMI defaults to an SSM lookup at /procal/<env>/ami/<service> (x86_64, baked by
# Packer). Override `ami_id` directly to pin a specific image.
variable "ami_id" {
  description = "Override AMI id. Empty string -> resolve via SSM parameter."
  type        = string
  default     = ""
}

variable "min_size" {
  description = "ASG minimum size (availability floor)."
  type        = number
}

variable "max_size" {
  description = "ASG maximum size."
  type        = number
}

variable "desired_capacity" {
  description = "ASG desired capacity."
  type        = number
  default     = null
}

variable "instance_profile_name" {
  description = "IAM instance profile name to attach (per-service least privilege)."
  type        = string
  default     = null
}

variable "key_name" {
  description = "EC2 key pair name for SSH access. Null -> no key pair on the launch template."
  type        = string
  default     = null
}

variable "container_port" {
  description = "Port the service listens on."
  type        = number
  default     = 8000
}

variable "health_check_path" {
  description = "Target group health check path."
  type        = string
  default     = "/health"
}

variable "target_cpu_utilization" {
  description = "Target-tracking scaling: average CPU %% target."
  type        = number
  default     = 60
}

variable "tags" {
  description = "Base tags."
  type        = map(string)
  default     = {}
}
