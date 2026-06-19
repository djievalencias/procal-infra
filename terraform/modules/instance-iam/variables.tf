# Inputs for the per-service EC2 instance role + profile.

variable "name_prefix" {
  type = string
}

variable "service" {
  description = "Service codename — drives names: <name_prefix>-<service>-{role,instance-profile}."
  type        = string
}

variable "policy_arns" {
  description = "Customer-managed policy ARNs to attach, keyed by a STATIC name (e.g. ssm, s3, secret, sqs). Keyed (not a list) so for_each keys are known at plan time even when the ARN values are computed at apply."
  type        = map(string)
  default     = {}
}

variable "permissions_boundary_name" {
  description = "Name of the required permissions-boundary policy (data-sourced by name, not hardcoded as an ARN)."
  type        = string
  default     = "LearnerRoleBoundary-Ch1"
}