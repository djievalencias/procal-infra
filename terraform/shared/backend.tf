terraform {
  # State bucket is created by ../bootstrap (run once, first). S3-native locking
  # (use_lockfile) — no DynamoDB table.
  backend "s3" {
    bucket       = "group5-procal-tfbucket"
    key          = "procal/shared/terraform.tfstate"
    region       = "ap-southeast-3"
    encrypt      = true
    use_lockfile = true
  }
}
