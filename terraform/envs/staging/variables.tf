variable "owner" {
  type        = string
  default     = "Valencia"
  description = "Resource owner tag — one of: Sherly | Valencia | Dedrick."
}

variable "env" {
  type        = string
  default     = "staging"
  description = "Environment name."
}

variable "rds_instance_class" {
  type        = string
  default     = "db.t4g.micro"
  description = "RDS instance class."
}

variable "rds_allocated_storage" {
  type        = number
  default     = 20
  description = "RDS allocated storage (GB)."
}

variable "secrets" {
  type = map(object({
    description = optional(string, "Managed app credentials.")
  }))
  description = "App secrets to create, keyed by service name set in terraform.tfvars."
}

variable "queues" {
  type = map(object({
    max_receive_count = optional(number, 5)
  }))
  description = "SQS queues to create, keyed by queue name set in terraform.tfvars."
}