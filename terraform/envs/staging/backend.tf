terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    # Bucket created by bootstrap/ (terraform/bootstrap creates group5-procal-bucket).
    bucket       = "group5-procal-bucket"
    key          = "procal/staging/terraform.tfstate"
    region       = "ap-southeast-3"
    encrypt      = true
    use_lockfile = true # S3-native locking; NO DynamoDB
  }
}
