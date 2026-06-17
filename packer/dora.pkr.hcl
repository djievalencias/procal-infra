# dora.pkr.hcl — golden AMI for dora (Python runtime + Alloy + systemd unit).
# Shares plugins/variables/locals with base.pkr.hcl. x86_64, SSM communicator.

source "amazon-ebs" "dora" {
  region        = var.region
  instance_type = var.instance_type
  source_ami    = data.amazon-ami.al2023_x86_64.id
  ssh_username  = var.ssh_username

  # SSM communicator — no inbound SSH, no key pair. The build instance gets an
  # IAM instance profile that allows SSM (AmazonSSMManagedInstanceCore).
  communicator         = "ssm"
  iam_instance_profile = "group5-procal-packer-build-role"

  ami_name        = "procal-${var.env}-dora-${local.timestamp}"
  ami_description = "procal dora — AL2023 x86_64, Python runtime + Alloy + systemd"

  tags = merge(local.common_tags, {
    Service     = "dora"
    Environment = var.env
    Name        = "procal-${var.env}-dora-${local.timestamp}"
  })
}

build {
  name    = "dora"
  sources = ["source.amazon-ebs.dora"]

  # Run the matching Ansible role (via the per-service playbook).
  provisioner "ansible" {
    playbook_file   = "${path.root}/../ansible/playbooks/dora.yml"
    use_proxy       = false
    galaxy_file     = "${path.root}/../ansible/requirements.yml"
    ansible_env_vars = ["ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg"]
    extra_arguments = ["--extra-vars", "dora_app_env=${var.env}"]
  }

  # Emit the built AMI id. The CI pipeline reads manifest.json and writes the
  # id to SSM Parameter Store at /procal/${var.env}/ami/dora, which the
  # Terraform asg-service launch template then reads.
  post-processor "manifest" {
    output     = "manifest-dora.json"
    strip_path = true
    custom_data = {
      service = "dora"
      env     = var.env
    }
  }
}
