terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # NO backend block on purpose: bootstrap uses LOCAL state.
  # This config is the chicken-and-egg solver that creates the S3
  # state bucket every other config's `backend "s3"` then points at.
}

provider "aws" {
  region = "ap-southeast-3"

  default_tags {
    tags = {
      Challenge   = "3"
      Group       = "5"
      Terraform   = "true"
      Owner       = var.owner
      Environment = "shared"
      Service     = "bootstrap"
      Project     = "procal"
    }
  }
}

variable "owner" {
  type        = string
  default     = "Dedrick"
  description = "Resource owner — one of: Sherly | Valencia | Dedrick."
}
