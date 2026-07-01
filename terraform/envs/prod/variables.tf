variable "owner" {
  type        = string
  description = "Resource owner tag — one of: Sherly | Valencia | Dedrick."
}

variable "env" {
  type        = string
  description = "Environment name."
}

variable "databases" {
  type = map(object({
    instance_class          = string
    allocated_storage       = number
    max_allocated_storage   = optional(number, 100)
    engine_version          = optional(string, "16")
    multi_az                = optional(bool, false)
    master_username         = optional(string, "procal")
    db_name                 = optional(string)
    backup_retention_period = optional(number, 7)
    deletion_protection     = optional(bool, false)
    skip_final_snapshot     = optional(bool, true)
    apply_immediately       = optional(bool, true)
  }))
  description = "Databases to create, keyed by database name."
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

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}

variable "loki_url" {
  type        = string
  default     = ""
  description = "Loki push endpoint for the alloy agent (/etc/alloy/endpoints.env). Empty until the observability workstream lands."
}

variable "mimir_url" {
  type        = string
  default     = ""
  description = "Mimir push endpoint for the alloy agent (/etc/alloy/endpoints.env). Empty until the observability workstream lands."
}