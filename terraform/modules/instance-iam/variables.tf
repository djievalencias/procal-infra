variable "env" {
  description = "Environment name (staging | prod)."
  type        = string
}

variable "service" {
  description = "Service name (maps | dora)."
  type        = string
}

variable "policy_arns" {
  description = "Customer-managed IAM policy ARNs to attach to the instance role."
  type        = list(string)
}

variable "permissions_boundary_name" {
  description = "Mandatory permissions boundary policy name (account rule)."
  type        = string
  default     = "LearnerRoleBoundary-Ch1"
}

variable "tags" {
  description = "Base tags."
  type        = map(string)
  default     = {}
}
