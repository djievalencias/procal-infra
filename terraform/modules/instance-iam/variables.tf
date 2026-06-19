# Inputs for the per-service EC2 instance role + profile.

variable "name_prefix" {
  type = string
}

variable "service" {
  description = "Service codename — drives names: <name_prefix>-<service>-{role,instance-profile}."
  type        = string
}

variable "policy_arns" {
  description = "Customer-managed IAM policy ARNs to attach to the role (e.g. the shared SSM policy, plus per-service secret/SQS/S3 policies). AWS-managed policies are denied on this account."
  type        = list(string)
  default     = []
}

variable "permissions_boundary_name" {
  description = "Name of the required permissions-boundary policy (data-sourced by name, not hardcoded as an ARN)."
  type        = string
  default     = "LearnerRoleBoundary-Ch1"
}