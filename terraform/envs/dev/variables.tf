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
# dev runs single-AZ where it can: pass a single subnet for the ASGs.
variable "app_subnet_count" {
  description = "How many private-app subnets the ASGs span (dev=1, prod=2)."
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

# --- Per-service ASG config: instance type + min/max ---
variable "services" {
  description = "Per-service ASG settings (maps, dora, backpack-api, tico)."
  type = map(object({
    instance_type = string
    min_size      = number
    max_size      = number
  }))
}

variable "acm_certificate_arn" {
  description = "ACM certificate ARN for the maps public ALB HTTPS listener (DNS-validated in the public zone)."
  type        = string
  default     = ""
}

variable "api_certificate_arn" {
  description = "ACM certificate ARN for the dedicated dora API ALB HTTPS listener. Must cover api_hostname (e.g. api-dev.procal.devopsinstitute.id)."
  type        = string
  default     = ""
}

variable "api_hostname" {
  description = "Public hostname for the dedicated dora API ALB (diego iOS app). Must be covered by api_certificate_arn."
  type        = string
  default     = "api-dev.procal.devopsinstitute.id"
}
