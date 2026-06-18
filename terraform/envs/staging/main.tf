# envs/staging — the staging environment root.
#
# P1 sets up this skeleton; it reads the shared foundation outputs (the
# integration contract) via terraform_remote_state. Teammates add their
# resources in SEPARATE files so they don't collide:
#   compute.tf [P2] — maps + dora aws_instance (stock AL2023 AMI + user_data)
#   data.tf    [P3] — staging RDS (Single-AZ, RDS-managed master password)
#   edge.tf    [P3] — private-zone A records -> each box's private IP (no ALB in staging)
# Everything references local.s.<output> (see ../../shared/outputs.tf).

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
