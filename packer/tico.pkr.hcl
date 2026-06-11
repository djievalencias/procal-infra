# tico.pkr.hcl — golden AMI for tico (Python runtime + Alloy + systemd unit).
# Shares plugins/variables/locals with base.pkr.hcl. x86_64, SSM communicator.

source "amazon-ebs" "tico" {
  region        = var.region
  instance_type = var.instance_type
  source_ami    = data.amazon-ami.al2023_x86_64.id
  ssh_username  = var.ssh_username

  communicator         = "ssm"
  iam_instance_profile = "procal-packer-build"

  ami_name        = "procal-${var.env}-tico-${local.timestamp}"
  ami_description = "procal tico — AL2023 x86_64, Python runtime + Alloy + systemd"

  tags = merge(local.common_tags, {
    Service     = "tico"
    Environment = var.env
    Name        = "procal-${var.env}-tico-${local.timestamp}"
  })
}

build {
  name    = "tico"
  sources = ["source.amazon-ebs.tico"]

  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/tico.yml"
    use_proxy        = false
    galaxy_file      = "${path.root}/../ansible/requirements.yml"
    ansible_env_vars = ["ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg"]
    extra_arguments  = ["--extra-vars", "tico_app_env=${var.env}"]
  }

  # CI reads manifest.json and writes the AMI id to SSM Parameter Store at
  # /procal/${var.env}/ami/tico for the Terraform asg-service launch template.
  post-processor "manifest" {
    output     = "manifest-tico.json"
    strip_path = true
    custom_data = {
      service = "tico"
      env     = var.env
    }
  }
}
