variable "env" {
  description = "Environment name."
  type        = string
  default     = "staging"
}

variable "state_bucket" {
  description = "Terraform state bucket, for reading shared remote state."
  type        = string
}

# --- maps box (single EC2 running maps; no ALB, no ASG) ---
variable "maps_instance_type" {
  description = "Instance type for the staging maps box."
  type        = string
  default     = "t3.small"
}

variable "maps_ami_id" {
  description = "Optional AMI override for the maps box; defaults to /group5-procal/staging/ami/maps (published by bake-amis)."
  type        = string
  default     = ""
}

# --- dora box (single EC2 running dora; no ALB, no ASG) ---
variable "dora_instance_type" {
  description = "Instance type for the staging dora box."
  type        = string
  default     = "t3.small"
}

variable "dora_ami_id" {
  description = "Optional AMI override for the dora box; defaults to /group5-procal/staging/ami/dora (published by bake-amis)."
  type        = string
  default     = ""
}

# --- RDS ---
variable "rds_instance_class" {
  description = "RDS instance class."
  type        = string
}

variable "rds_allocated_storage" {
  description = "RDS allocated storage (GB)."
  type        = number
  default     = 20
}

# Master password is RDS-managed (manage_master_user_password in modules/data) —
# no var, no TF_VAR, never in state. The app's per-service DB role password lives
# in the group5-procal-<env>-rds-sm secret (populated out-of-band).
