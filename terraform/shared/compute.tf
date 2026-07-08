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
  source      = "../modules/instance"
  name_prefix = var.name_prefix
  service     = "bitbucket-runner"
  # t3.large (8GB): the box hosts the shell runners (Sonar, JS/TS analyzer forks
  # a memory-hungry embedded Node — a single scan already OOM-thrashed t3.small)
  # AND, as we migrate CI off Bitbucket cloud minutes, the new Docker runners:
  # a per-repo idle runner container each (procal-infra/dora/maps/boots) plus
  # containerized terraform/build/deploy steps. 4GB couldn't hold that alongside
  # a Sonar scan; 8GB gives real headroom.
  instance_type               = "t3.large"
  root_volume_size            = 20
  subnet_id                   = module.network.staging_private_subnet_ids[0]
  security_group_ids          = [module.network.sg_bitbucket_runner_id]
  instance_profile_name       = module.iam_bitbucket_runner.instance_profile_name
  associate_public_ip_address = false
  tags                        = { Service = "bitbucket-runner" }
}