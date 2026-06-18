variable "name_prefix" {
  type        = string
  description = "Prefix for naming resources."
}

variable "secrets" {
  type = map(object({
    description = optional(string, "Managed app credentials.")
  }))
  description = "App secrets to create, keyed by service name."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}