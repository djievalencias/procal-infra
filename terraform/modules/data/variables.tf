variable "env" {
  type        = string
  description = "Environment name (staging | prod)."
}

variable "subnet_ids" {
  type        = list(string)
  description = "Private subnet ids for the DB subnet group."
}

variable "security_group_ids" {
  type        = list(string)
  description = "Security group ids to attach."
}

variable "instance_class" {
  type        = string
  default     = "db.t4g.micro"
  description = "RDS instance class."
}

variable "multi_az" {
  type        = bool
  default     = false
  description = "Whether to run Multi-AZ. False in staging, true in prod."
}

variable "allocated_storage" {
  type        = number
  default     = 20
  description = "RDS allocated storage (GB)."
}

variable "max_allocated_storage" {
  type        = number
  default     = 100
  description = "RDS maximum allocated storage (GB)."
}

variable "engine_version" {
  type        = string
  default     = "16"
  description = "Postgres major version."
}

variable "master_username" {
  type        = string
  default     = "procal"
  description = "The master role name."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}
