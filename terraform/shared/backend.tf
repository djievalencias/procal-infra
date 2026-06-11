terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    # Bucket created by bootstrap/ (procal-tfstate-<acct>). Set via -backend-config
    # or fill in after bootstrap: bucket = "group5-procal-tfstate-<acct>".
    key          = "procal/shared/terraform.tfstate"
    region       = "ap-southeast-3"
    encrypt      = true
    use_lockfile = true # S3-native locking; NO DynamoDB
  }
}
