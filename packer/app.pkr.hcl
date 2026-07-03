packer {
  required_plugins {
    amazon  = { source = "github.com/hashicorp/amazon", version = "~> 1.3" }
    ansible = { source = "github.com/hashicorp/ansible", version = "~> 1.1" }
  }
}
variable "git_sha" {
  type    = string
  default = "dev"
}

# Instance profile carrying SSM core (shared/iam.tf → module.iam_packer_build).
# The build instance connects over Session Manager, so it needs this profile.
variable "instance_profile" {
  type    = string
  default = "group5-procal-packer-build-instance-profile"
}

source "amazon-ebs" "app" {
  region        = "ap-southeast-3"
  instance_type = "t3.small"
  ssh_username  = "ubuntu"
  ami_name      = "group5-procal-app-${var.git_sha}"

  # This account has no default VPC — build in the self-owned VPC's mgmt-public
  # subnet and connect over SSM Session Manager (no public SSH ingress, no
  # bastion). The instance egresses to the SSM endpoints via the IGW; Packer
  # (running as learner-atlantis-role) opens the session and tunnels SSH over it.
  communicator         = "ssh"
  ssh_interface        = "session_manager"
  iam_instance_profile = var.instance_profile
  subnet_filter {
    filters   = { "tag:Name" = "group5-procal-mgmt-public-3a" }
    most_free = true
    random    = false
  }

  source_ami_filter {
    filters     = { name = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*", root-device-type = "ebs" }
    owners      = ["099720109477"]
    most_recent = true
  }
  tags = { Name = "group5-procal-app", role = "app", built = var.git_sha, Owner = "group5" }
}
build {
  sources = ["source.amazon-ebs.app"]
  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/bake.yml"
    galaxy_file      = "${path.root}/../ansible/requirements.yml"
    user             = "ubuntu"
    ansible_env_vars = ["ANSIBLE_ROLES_PATH=${path.root}/../ansible/roles"]
  }
}
