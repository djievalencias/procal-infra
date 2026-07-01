module "sonarqube_ec2" {
  source                      = "../modules/instance"
  name_prefix                 = var.name_prefix
  service                     = "sonarqube"
  instance_type               = "t3.medium"
  root_volume_size            = 20
  subnet_id                   = module.network.staging_private_subnet_ids[0]
  security_group_ids          = [module.network.sg_sonarqube_id]
  instance_profile_name       = module.iam_sonarqube.instance_profile_name
  associate_public_ip_address = false
  tags                        = { Service = "sonarqube" }
}

module "grafana_ec2" {
  source                      = "../modules/instance"
  name_prefix                 = var.name_prefix
  service                     = "grafana"
  instance_type               = "t3.medium"
  root_volume_size            = 20
  subnet_id                   = module.network.staging_private_subnet_ids[0]
  security_group_ids          = [module.network.sg_grafana_id]
  instance_profile_name       = module.iam_grafana.instance_profile_name
  associate_public_ip_address = false
  tags                        = { Service = "grafana" }
}

module "bitbucket_runner_ec2" {
  source                      = "../modules/instance"
  name_prefix                 = var.name_prefix
  service                     = "bitbucket-runner"
  instance_type               = "t3.small"
  root_volume_size            = 20
  subnet_id                   = module.network.staging_private_subnet_ids[0]
  security_group_ids          = [module.network.sg_bitbucket_runner_id]
  instance_profile_name       = module.iam_bitbucket_runner.instance_profile_name
  associate_public_ip_address = false
  tags                        = { Service = "bitbucket-runner" }
}