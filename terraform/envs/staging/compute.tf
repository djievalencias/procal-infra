module "maps_ec2" {
  source                      = "../../modules/instance"
  name_prefix                 = local.name_prefix
  service                     = "maps"
  instance_type               = "t3.small"
  key_name                    = "Group2-aform-dedrick-keypair"
  root_volume_size            = 20
  subnet_id                   = local.s.staging_private_subnet_ids[0]
  security_group_ids          = [local.s.sg_staging_maps_id]
  instance_profile_name       = module.iam_maps.instance_profile_name
  associate_public_ip_address = false
}

module "dora_ec2" {
  source                      = "../../modules/instance"
  name_prefix                 = local.name_prefix
  service                     = "dora"
  instance_type               = "t3.micro"
  key_name                    = "Group2-aform-dedrick-keypair"
  root_volume_size            = 20
  subnet_id                   = local.s.staging_private_subnet_ids[0]
  security_group_ids          = [local.s.sg_staging_dora_id]
  instance_profile_name       = module.iam_dora.instance_profile_name
  associate_public_ip_address = false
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
#   queue_arn       = local.s.boots_queue_arn        # P3: output of modules/sns-sqs
#   smtp_secret_arn = local.s.boots_smtp_secret_arn  # P3: output of shared/secrets.tf
# }
