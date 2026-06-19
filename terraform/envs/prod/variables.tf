variable "owner" {
  type        = string
  default     = "Dedrick"
  description = "Resource owner tag — one of: Sherly | Valencia | Dedrick."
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
