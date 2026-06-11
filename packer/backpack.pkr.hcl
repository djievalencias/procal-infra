# backpack.pkr.hcl — golden AMI for backpack (Python runtime + Alloy + the
# backpack-api/projector systemd units). Shares base.pkr.hcl. x86_64, SSM.

source "amazon-ebs" "backpack" {
  region        = var.region
  instance_type = var.instance_type
  source_ami    = data.amazon-ami.al2023_x86_64.id
  ssh_username  = var.ssh_username

  communicator         = "ssm"
  iam_instance_profile = "procal-packer-build"

  ami_name        = "procal-${var.env}-backpack-${local.timestamp}"
  ami_description = "procal backpack — AL2023 x86_64, Python runtime + Alloy + systemd"

  tags = merge(local.common_tags, {
    Service     = "backpack"
    Environment = var.env
    Name        = "procal-${var.env}-backpack-${local.timestamp}"
  })
}

build {
  name    = "backpack"
  sources = ["source.amazon-ebs.backpack"]

  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/backpack.yml"
    use_proxy        = false
    galaxy_file      = "${path.root}/../ansible/requirements.yml"
    ansible_env_vars = ["ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg"]
    extra_arguments  = ["--extra-vars", "backpack_app_env=${var.env}"]
  }

  # CI reads manifest.json and writes the AMI id to SSM Parameter Store at
  # /procal/${var.env}/ami/backpack for the Terraform asg-service launch template.
  post-processor "manifest" {
    output     = "manifest-backpack.json"
    strip_path = true
    custom_data = {
      service = "backpack"
      env     = var.env
    }
  }
}
