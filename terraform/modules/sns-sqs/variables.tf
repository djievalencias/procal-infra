variable "name_prefix" {
  type        = string
  description = "Prefix for naming resources."
}

variable "queues" {
  type = map(object({
    max_receive_count = optional(number, 5)
  }))
  description = "SQS queues to create, keyed by queue name."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}