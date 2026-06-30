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

#
# boots Lambda — the module is BUILT + tested (../../modules/boots, owned by P1).
# Left COMMENTED until P3's sns-sqs queue + the SMTP secret exist and are exported
# from the shared outputs. Uncomment then — nothing else changes: the function is
# created with a placeholder zip and lifecycle.ignore_changes keeps the
# boots-learner-5 pipeline (`update-function-code`) as the owner of the CODE.
#
# module "boots" {
#   source          = "../../modules/boots"
#   env             = local.env
#   queue_arn       = data.terraform_remote_state.shared.outputs.boots_queue_arn        # P3: output of modules/sns-sqs
#   smtp_secret_arn = data.terraform_remote_state.shared.outputs.boots_smtp_secret_arn  # P3: output of shared/secrets.tf
# }
