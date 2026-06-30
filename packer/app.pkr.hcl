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
source "amazon-ebs" "app" {
  region        = "ap-southeast-3"
  instance_type = "t3.small"
  ssh_username  = "ubuntu"
  ami_name      = "group5-procal-app-${var.git_sha}"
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
    playbook_file = "${path.root}/../ansible/playbooks/bake.yml"
    galaxy_file   = "${path.root}/../ansible/requirements.yml"
    user          = "ubuntu"
  }
}
