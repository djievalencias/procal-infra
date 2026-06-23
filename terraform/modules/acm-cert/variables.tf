variable "domain_name" {
  type        = string
  description = "The domain name for the ACM certificate."
}

variable "subject_alternative_names" {
  type        = list(string)
  default     = []
  description = "A list of subject alternative names for the ACM certificate."
}

variable "zone_id" {
  type        = string
  description = "The Route 53 hosted zone ID for the domain."
}

variable "tags" {
  type        = map(string)
  default     = {}
  description = "Base tags merged onto every resource."
}