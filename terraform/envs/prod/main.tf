# Prod environment root. Reads the shared foundation outputs via
# terraform_remote_state; resources live in compute.tf / data.tf / events.tf /
# secrets.tf / iam.tf / edge.tf so they don't collide.

data "terraform_remote_state" "shared" {
  backend = "s3"
  config = {
    bucket = "group5-procal-tfbucket"
    key    = "procal/shared/terraform.tfstate"
    region = "ap-southeast-3"
  }
}

locals {
  name_prefix = "group5-procal-${var.env}"
  s           = data.terraform_remote_state.shared.outputs
}
