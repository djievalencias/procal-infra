provider "aws" {
  region = "ap-southeast-3"

  default_tags {
    tags = {
      Challenge   = "3"
      Group       = "5"
      Terraform   = "true"
      Owner       = var.owner
      Environment = "all"
      Project     = "procal"
    }
  }
}

variable "owner" {
  type        = string
  default     = "Dedrick"
  description = "Resource owner — one of: Sherly | Valencia | Dedrick."
}
