variable "env" {
  type        = string
  description = "Environment name (staging | prod). Used in group5-procal-<env>-boots."
}

variable "queue_arn" {
  type        = string
  description = "ARN of this env's boots SQS notifications queue (from P3's sns-sqs module)."
}

variable "smtp_from" {
  type        = string
  default     = "dedrick26@dev1.idserve.net"
  description = "Verified SES From address boots sends mail as."
}

variable "smtp_from_name" {
  type        = string
  default     = "Project Cost Calculator"
  description = "Display name on outgoing mail."
}

variable "maps_url" {
  type        = string
  description = "Base URL for approval-email deep links (this env's maps)."
}

variable "batch_size" {
  type        = number
  default     = 10
  description = "Max SQS messages delivered per Lambda invocation."
}

variable "permissions_boundary_name" {
  type        = string
  default     = "LearnerRoleBoundary-Ch1"
  description = "Mandatory IAM permissions-boundary on the exec role (Learners account). \"\" to disable."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags."
}
