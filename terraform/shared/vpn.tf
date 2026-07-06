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

# ── VPN-client return routes (the formerly-deferred piece). ──────────────────
# The box exempts VPC-bound client traffic from NAT (see the openvpn role's
# iptables carve-out) so SGs see real 10.8.0.x client sources — which is what
# every `staging_vpn_cidr` SG rule was written against. That only works if the
# private route tables know the way back to the clients: via the OpenVPN box's
# ENI (source_dest_check is off on the instance for exactly this).
resource "aws_route" "vpn_clients_staging" {
  route_table_id         = module.network.staging_private_route_table_id
  destination_cidr_block = var.staging_vpn_cidr
  network_interface_id   = aws_instance.openvpn.primary_network_interface_id
}

resource "aws_route" "vpn_clients_prod" {
  route_table_id         = module.network.prod_private_route_table_id
  destination_cidr_block = var.staging_vpn_cidr
  network_interface_id   = aws_instance.openvpn.primary_network_interface_id
}

# The mentor-owned private zone answers only inside VPCs it is ASSOCIATED with.
# It predates this VPC (it's attached to the old 172.31.x one), so without this
# association the VPC resolver returns 0 answers for every *.private name —
# records exist, but the zone is invisible here. Additive and same-account.
resource "aws_route53_zone_association" "private_zone_this_vpc" {
  zone_id = data.aws_route53_zone.private.zone_id
  vpc_id  = module.network.vpc_id
}
