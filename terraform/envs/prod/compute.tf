module "maps_asg" {
  source                = "../../modules/service-asg"
  name_prefix           = local.name_prefix
  service               = "maps"
  vpc_id                = data.terraform_remote_state.shared.outputs.vpc_id
  subnet_ids            = data.terraform_remote_state.shared.outputs.prod_private_subnet_ids
  security_group_ids    = [data.terraform_remote_state.shared.outputs.sg_prod_maps_id]
  instance_profile_name = module.iam_maps.instance_profile_name
  instance_type         = "t3.micro"
  root_volume_size      = 20
  app_port              = 5173
  use_baked_ami         = true
  tags                  = local.app_tags["maps"]
  user_data             = local.maps_user_data
}

module "dora_asg" {
  source                = "../../modules/service-asg"
  name_prefix           = local.name_prefix
  service               = "dora"
  vpc_id                = data.terraform_remote_state.shared.outputs.vpc_id
  subnet_ids            = data.terraform_remote_state.shared.outputs.prod_private_subnet_ids
  security_group_ids    = [data.terraform_remote_state.shared.outputs.sg_prod_dora_id]
  instance_profile_name = module.iam_dora.instance_profile_name
  instance_type         = "t3.micro"
  root_volume_size      = 20
  app_port              = 8000
  use_baked_ami         = true
  tags                  = local.app_tags["dora"]
  user_data             = local.dora_user_data
}

# boots email-worker Lambda — consumes this env's boots-notifications queue and
# sends via the SES v2 API (exec-role auth; no SMTP credentials — see
# modules/boots). Code is owned by the boots-learner-5 pipeline
# (update-function-code); Terraform ships a placeholder zip and ignores code drift.
module "boots" {
  source    = "../../modules/boots"
  env       = var.env
  queue_arn = module.events.queue_arns["boots-notifications"]
  maps_url  = "https://group5-procal.devopsinstitute.id"
}
