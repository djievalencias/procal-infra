# grafana.pkr.hcl — golden AMI for the observability "obs" box: Grafana + Loki +
# Mimir + Tempo + Alloy. Shares base.pkr.hcl. x86_64, SSM communicator.

source "amazon-ebs" "grafana" {
  region        = var.region
  instance_type = var.instance_type
  source_ami    = data.amazon-ami.al2023_x86_64.id
  ssh_username  = var.ssh_username

  communicator         = "ssm"
  iam_instance_profile = "group5-procal-packer-build-role"

  ami_name        = "procal-${var.env}-grafana-${local.timestamp}"
  ami_description = "procal grafana — AL2023 x86_64, Grafana + Loki/Mimir/Tempo + Alloy"

  tags = merge(local.common_tags, {
    Service     = "grafana"
    Environment = var.env
    Name        = "procal-${var.env}-grafana-${local.timestamp}"
  })
}

build {
  name    = "grafana"
  sources = ["source.amazon-ebs.grafana"]

  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/grafana.yml"
    use_proxy        = false
    galaxy_file      = "${path.root}/../ansible/requirements.yml"
    ansible_env_vars = ["ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg"]
  }

  # CI writes the AMI id to SSM at /group5-procal/shared/ami/grafana.
  post-processor "manifest" {
    output     = "manifest-grafana.json"
    strip_path = true
    custom_data = {
      service = "grafana"
      env     = var.env
    }
  }
}
