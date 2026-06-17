# ci-runner.pkr.hcl — golden AMI for the in-VPC Bitbucket shell runner (Java +
# runner agent + SonarScanner CLI + Alloy). Shares base.pkr.hcl. x86_64, SSM.

source "amazon-ebs" "ci-runner" {
  region        = var.region
  instance_type = var.instance_type
  source_ami    = data.amazon-ami.al2023_x86_64.id
  ssh_username  = var.ssh_username

  communicator         = "ssm"
  iam_instance_profile = "group5-procal-packer-build-role"

  ami_name        = "procal-${var.env}-ci-runner-${local.timestamp}"
  ami_description = "procal ci-runner — AL2023 x86_64, Bitbucket shell runner + sonar-scanner + Alloy"

  tags = merge(local.common_tags, {
    Service     = "ci-runner"
    Environment = var.env
    Name        = "procal-${var.env}-ci-runner-${local.timestamp}"
  })
}

build {
  name    = "ci-runner"
  sources = ["source.amazon-ebs.ci-runner"]

  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/ci-runner.yml"
    use_proxy        = false
    galaxy_file      = "${path.root}/../ansible/requirements.yml"
    ansible_env_vars = ["ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg"]
  }

  # CI writes the AMI id to SSM at /group5-procal/shared/ami/ci-runner.
  post-processor "manifest" {
    output     = "manifest-ci-runner.json"
    strip_path = true
    custom_data = {
      service = "ci-runner"
      env     = var.env
    }
  }
}
