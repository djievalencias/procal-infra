variable "name_prefix" {
  type        = string
  description = "Prefix for naming resources."
}

variable "secrets" {
  type = map(object({
    recovery_window_in_days = optional(number, 0)
    description             = optional(string, "Managed app credentials.")
  }))
  description = "App secrets to create, keyed by service name."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}