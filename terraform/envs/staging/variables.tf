variable "env" {
  description = "Environment name."
  type        = string
  default     = "dev"
}

variable "state_bucket" {
  description = "Terraform state bucket (procal-tfstate-<acct>), for reading shared remote state."
  type        = string
}

# --- Per-env subnet selection ---
variable "app_subnet_count" {
  description = "How many private-app subnets to consider (dev=1)."
  type        = number
  default     = 1
}

# --- RDS ---
variable "rds_instance_class" {
  description = "RDS instance class."
  type        = string
}

variable "rds_multi_az" {
  description = "RDS Multi-AZ (prod only)."
  type        = bool
}

variable "rds_allocated_storage" {
  description = "RDS allocated storage (GB)."
  type        = number
  default     = 20
}

variable "rds_master_password" {
  description = "RDS master password (wire from Secrets Manager / TF_VAR in CI)."
  type        = string
  sensitive   = true
}

# --- Dev box (single EC2 running dora + maps; no ALB, no ASG) ---
variable "dev_instance_type" {
  description = "Instance type for the single dev box."
  type        = string
  default     = "t3.small"
}

variable "dev_ami_id" {
  description = "AMI for the dev box (Packer-baked image running dora + maps). Required at apply time."
  type        = string
  default     = ""
}

variable "api_hostname" {
  description = "Hostname pointed (A record) at the dev box's private IP for diego/dev. Reached over the VPN."
  type        = string
  default     = "api-dev.procal.devopsinstitute.id"
}
