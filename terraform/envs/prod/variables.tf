variable "env" {
  description = "Environment name."
  type        = string
  default     = "prod"
}

variable "state_bucket" {
  description = "Terraform state bucket, for reading shared remote state."
  type        = string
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

# --- Per-service ASG config: instance type + min/max ---
variable "services" {
  description = "Per-service ASG settings (maps, dora)."
  type = map(object({
    instance_type = string
    min_size      = number
    max_size      = number
  }))
}

# --- dora public ALB cert ---
# No ACM cert exists yet for group5-procal-api.devopsinstitute.id; request one
# (DNS-validated in devopsinstitute.id) before the dora HTTPS listener applies.
variable "api_certificate_arn" {
  description = "ACM certificate ARN for the dora public ALB HTTPS listener (covers group5-procal-api.devopsinstitute.id)."
  type        = string
  default     = ""
}
