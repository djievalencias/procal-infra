terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    # Used to fetch Atlassian's IP-ranges feed for the Atlantis ALB allowlist.
    http = {
      source  = "hashicorp/http"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region = "ap-southeast-3"

  default_tags {
    tags = {
      Project     = "procal"
      Challenge   = "3"
      Group       = "5"
      Terraform   = "true"
      Owner       = var.owner
      Environment = "shared"
    }
  }
}
