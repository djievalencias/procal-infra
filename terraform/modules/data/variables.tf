variable "env" {
  description = "Environment name (staging | prod)."
  type        = string
}

variable "subnet_ids" {
  description = "Private data subnet ids for the DB subnet group (span both AZs)."
  type        = list(string)
}

variable "security_group_ids" {
  description = "Security group ids for the RDS instance (sg-rds)."
  type        = list(string)
}

variable "instance_class" {
  description = "RDS instance class (e.g. db.t3.small staging, db.m5.large prod) — x86."
  type        = string
  default     = "db.t3.small"
}

variable "multi_az" {
  description = "Multi-AZ (true in prod only)."
  type        = bool
  default     = false
}

variable "allocated_storage" {
  description = "Allocated storage in GB."
  type        = number
  default     = 20
}

variable "max_allocated_storage" {
  description = "Storage autoscaling ceiling in GB."
  type        = number
  default     = 100
}

variable "engine_version" {
  description = "Postgres engine version."
  type        = string
  default     = "16"
}

variable "master_username" {
  description = "Master DB username."
  type        = string
  default     = "procal"
}

variable "master_password" {
  description = "Master DB password (from Secrets Manager in the env composition)."
  type        = string
  sensitive   = true
}

variable "tags" {
  description = "Base tags."
  type        = map(string)
  default     = {}
}
