provider "aws" {
  region = "ap-southeast-3"

  default_tags {
    tags = {
      Challenge   = "3"
      Group       = "5"
      Terraform   = "true"
      Owner       = var.owner
      Project     = "procal"
      Environment = "staging"
    }
  }
}

variable "owner" {
  type        = string
  default     = "Dedrick"
  description = "Resource owner — one of: Sherly | Valencia | Dedrick."
}
