# maps.pkr.hcl — golden AMI for maps (Node runtime + Alloy + systemd unit).
# Shares plugins/variables/locals with base.pkr.hcl. x86_64, SSM communicator.

source "amazon-ebs" "maps" {
  region        = var.region
  instance_type = var.instance_type
  source_ami    = data.amazon-ami.al2023_x86_64.id
  ssh_username  = var.ssh_username

  communicator         = "ssm"
  iam_instance_profile = "group5-procal-packer-build-role"

  ami_name        = "procal-${var.env}-maps-${local.timestamp}"
  ami_description = "procal maps — AL2023 x86_64, Node runtime + Alloy + systemd"

  tags = merge(local.common_tags, {
    Service     = "maps"
    Environment = var.env
    Name        = "procal-${var.env}-maps-${local.timestamp}"
  })
}

build {
  name    = "maps"
  sources = ["source.amazon-ebs.maps"]

  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/maps.yml"
    use_proxy        = false
    galaxy_file      = "${path.root}/../ansible/requirements.yml"
    ansible_env_vars = ["ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg"]
    extra_arguments  = ["--extra-vars", "maps_app_env=${var.env}"]
  }

  # CI reads manifest.json and writes the AMI id to SSM Parameter Store at
  # /procal/${var.env}/ami/maps for the Terraform asg-service launch template.
  post-processor "manifest" {
    output     = "manifest-maps.json"
    strip_path = true
    custom_data = {
      service = "maps"
      env     = var.env
    }
  }
}
