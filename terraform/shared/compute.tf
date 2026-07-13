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

resource "aws_ebs_volume" "sonarqube_data" {
  availability_zone = module.sonarqube_ec2.availability_zone
  size              = var.sonarqube_data_volume_size
  type              = "gp3"
  encrypted         = true
  tags              = { Name = "${var.name_prefix}-sonarqube-data" }
}

resource "aws_volume_attachment" "sonarqube_data" {
  device_name = "/dev/sdf" # Nitro surfaces this as /dev/nvme1n1 (the prepare script handles it)
  volume_id   = aws_ebs_volume.sonarqube_data.id
  instance_id = module.sonarqube_ec2.instance_id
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
  instance_type               = "t3.large"
  root_volume_size            = 20
  subnet_id                   = module.network.staging_private_subnet_ids[0]
  security_group_ids          = [module.network.sg_bitbucket_runner_id]
  instance_profile_name       = module.iam_bitbucket_runner.instance_profile_name
  associate_public_ip_address = false
  tags                        = { Service = "bitbucket-runner" }
}

module "gitea_runner_ec2" {
  source                      = "../modules/instance"
  name_prefix                 = var.name_prefix
  service                     = "gitea-runner"
  instance_type               = "t3.large"
  root_volume_size            = 20
  subnet_id                   = module.network.staging_private_subnet_ids[0]
  security_group_ids          = [module.network.sg_gitea_runner_id]
  instance_profile_name       = module.iam_gitea_runner.instance_profile_name
  associate_public_ip_address = false
  # 2, not the default 1: act_runner jobs are docker containers one network hop
  # from IMDS; Gitea deploy lanes authenticate instance-profile -> AssumeRole
  # (no OIDC in Gitea Actions), so job containers must reach instance creds.
  metadata_hop_limit = 2
  tags               = { Service = "gitea-runner" }
}