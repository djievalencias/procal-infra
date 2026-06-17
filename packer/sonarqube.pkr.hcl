# sonarqube.pkr.hcl — golden AMI for SonarQube (Java + SonarQube + Alloy).
# Shares base.pkr.hcl. x86_64, SSM communicator. Data is on a runtime EBS volume.

source "amazon-ebs" "sonarqube" {
  region        = var.region
  instance_type = var.instance_type
  source_ami    = data.amazon-ami.al2023_x86_64.id
  ssh_username  = var.ssh_username

  communicator         = "ssm"
  iam_instance_profile = "group5-procal-packer-build-role"

  ami_name        = "procal-${var.env}-sonarqube-${local.timestamp}"
  ami_description = "procal sonarqube — AL2023 x86_64, Java 17 + SonarQube + Alloy"

  tags = merge(local.common_tags, {
    Service     = "sonarqube"
    Environment = var.env
    Name        = "procal-${var.env}-sonarqube-${local.timestamp}"
  })
}

build {
  name    = "sonarqube"
  sources = ["source.amazon-ebs.sonarqube"]

  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/sonarqube.yml"
    use_proxy        = false
    galaxy_file      = "${path.root}/../ansible/requirements.yml"
    ansible_env_vars = ["ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg"]
  }

  # CI writes the AMI id to SSM at /group5-procal/shared/ami/sonarqube.
  post-processor "manifest" {
    output     = "manifest-sonarqube.json"
    strip_path = true
    custom_data = {
      service = "sonarqube"
      env     = var.env
    }
  }
}
