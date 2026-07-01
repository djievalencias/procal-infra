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
    db_name                 = optional(string)
    backup_retention_period = optional(number, 7)
    deletion_protection     = optional(bool, false)
    skip_final_snapshot     = optional(bool, true)
    apply_immediately       = optional(bool, true)
  }))
  description = "Databases to create, keyed by database name."
}

variable "storage_encrypted" {
  type        = bool
  default     = false
  description = "Encrypt storage at rest (SSE-KMS). Defaults to false — the learner SSO identity lacks KMS perms, and toggling it on an existing instance forces a replace. Enable via tfvars on the learner-atlantis-role apply path."
}

variable "manage_master_user_password" {
  type        = bool
  default     = false
  description = "Let RDS manage the master password in Secrets Manager (needs KMS). When false, the module generates a password and stores it in its own secret."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}
