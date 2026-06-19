variable "name_prefix" {
  type        = string
  description = "Prefix for naming resources."
}

variable "subnet_ids" {
  type        = list(string)
  description = "Private subnet ids for the DB subnet group."
}

variable "security_group_ids" {
  type        = list(string)
  description = "Security group ids attached to every database instance."
}

variable "databases" {
  type = map(object({
    instance_class          = string
    allocated_storage       = number
    max_allocated_storage   = optional(number, 100)
    engine_version          = optional(string, "16")
    multi_az                = optional(bool, false)
    master_username         = optional(string, "procal")
    backup_retention_period = optional(number, 7)
    deletion_protection     = optional(bool, false)
    skip_final_snapshot     = optional(bool, true)
    apply_immediately       = optional(bool, true)
  }))
  description = "Databases to create, keyed by database name."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}
