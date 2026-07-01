module "maps_ec2" {
  source                      = "../../modules/instance"
  name_prefix                 = local.name_prefix
  service                     = "maps"
  instance_type               = "t3.small"
  root_volume_size            = 20
  subnet_id                   = data.terraform_remote_state.shared.outputs.staging_private_subnet_ids[0]
  security_group_ids          = [data.terraform_remote_state.shared.outputs.sg_staging_maps_id]
  instance_profile_name       = module.iam_maps.instance_profile_name
  associate_public_ip_address = false
  tags                        = local.app_tags["maps"]
  user_data                   = local.maps_user_data
}

module "dora_ec2" {
  source                      = "../../modules/instance"
  name_prefix                 = local.name_prefix
  service                     = "dora"
  instance_type               = "t3.micro"
  root_volume_size            = 20
  subnet_id                   = data.terraform_remote_state.shared.outputs.staging_private_subnet_ids[0]
  security_group_ids          = [data.terraform_remote_state.shared.outputs.sg_staging_dora_id]
  instance_profile_name       = module.iam_dora.instance_profile_name
  associate_public_ip_address = false
  tags                        = local.app_tags["dora"]
  user_data                   = local.dora_user_data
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
#   env             = var.env
#   queue_arn       = data.terraform_remote_state.shared.outputs.boots_queue_arn        # P3: output of modules/sns-sqs
#   smtp_secret_arn = data.terraform_remote_state.shared.outputs.boots_smtp_secret_arn  # P3: output of shared/secrets.tf
# }
