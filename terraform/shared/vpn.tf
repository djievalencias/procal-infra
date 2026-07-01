# Self-hosted OpenVPN box: a dedicated EC2 in the mgmt-public subnet with a
# stable EIP, replacing the old 172.31 learner VPN as the way into the private
# subnets. Provisioned here; the OpenVPN install itself is deferred (do it over
# SSM, then add the client-CIDR -> ENI routes on the private route tables).
#
# source_dest_check is off so the box can route client traffic into the VPC.

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Instance role + profile: SSM only (Session Manager admin, no SSH key needed).
module "openvpn_iam" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "openvpn"
  policy_arns = { ssm = aws_iam_policy.ssm_access.arn }
}

resource "aws_instance" "openvpn" {
  ami                         = data.aws_ami.al2023.id
  instance_type               = var.openvpn_instance_type
  subnet_id                   = module.network.mgmt_public_subnet_id
  vpc_security_group_ids      = [module.network.sg_openvpn_id]
  iam_instance_profile        = module.openvpn_iam.instance_profile_name
  key_name                    = var.openvpn_key_name
  source_dest_check           = false
  user_data_replace_on_change = true
  user_data = templatefile("${path.module}/templates/openvpn-bootstrap.sh.tftpl", {
    endpoint    = aws_eip.openvpn.public_ip
    vpc_cidr    = "10.20.0.0"
    vpc_netmask = "255.255.0.0"
    clients     = ["sherly", "dedrick", "valen"]
  })

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  # Inventory/SSM-targeting tags for future Ansible work (see grafana_ec2).
  # env = "mgmt" (not "shared"): isolates this AL2023, network-critical box from
  # any bulk env_shared run — the Ubuntu-oriented roles would break on it anyway.
  tags = { Name = "${var.name_prefix}-openvpn", project = "procal", service = "openvpn", env = "mgmt" }
}

# EIP is allocated independently of the instance so its address is known before
# the instance is created and can be templated into user_data (no dependency
# cycle). The association is a separate resource.
resource "aws_eip" "openvpn" {
  domain = "vpc"
  tags   = { Name = "${var.name_prefix}-openvpn-eip" }
}

resource "aws_eip_association" "openvpn" {
  instance_id   = aws_instance.openvpn.id
  allocation_id = aws_eip.openvpn.id
}
