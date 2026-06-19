# envs/prod — the prod environment root.
#
# P1 sets up this skeleton; it reads the shared foundation outputs (the
# integration contract) via terraform_remote_state. Teammates add their
# resources in SEPARATE files so they don't collide:
#   compute.tf [P2] — maps + dora ASGs via module.service-asg (launch template + user_data)
#   data.tf    [P3] — prod RDS (RDS-managed master password)
#   edge.tf    [P3] — public ALB (HTTPS via maps_certificate_arn; default->maps,
#                     host-rule group5-procal-api.*->dora) + internal ALB (HTTP :8000)
#                     + target groups + listeners + Route 53 alias records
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
  s   = data.terraform_remote_state.shared.outputs
  env = "prod"
  name_prefix = "group5-procal-${local.env}"
}
