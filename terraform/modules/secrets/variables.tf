variable "env" {
  type        = string
  description = "Environment name (staging | prod)."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}