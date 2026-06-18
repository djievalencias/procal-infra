variable "env" {
  type        = string
  default     = "staging"
  description = "Environment name (staging | prod)."
}

variable "max_receive_count" {
  type        = number
  default     = 5
  description = "Times boots may fail a message before SQS moves it to the DLQ."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}