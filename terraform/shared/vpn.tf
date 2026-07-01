data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

module "openvpn_iam" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "openvpn"
  policy_arns = { ssm = aws_iam_policy.ssm_access.arn }
}

resource "aws_instance" "openvpn" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.openvpn_instance_type
  subnet_id              = module.network.mgmt_public_subnet_id
  vpc_security_group_ids = [module.network.sg_openvpn_id]
  iam_instance_profile   = module.openvpn_iam.instance_profile_name
  key_name               = var.openvpn_key_name
  source_dest_check      = false

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }
  tags = { Name = "${var.name_prefix}-openvpn", Service = "openvpn" }
}

resource "aws_eip" "openvpn" {
  domain = "vpc"
  tags   = { Name = "${var.name_prefix}-openvpn-eip" }
}

resource "aws_eip_association" "openvpn" {
  instance_id   = aws_instance.openvpn.id
  allocation_id = aws_eip.openvpn.id
}
