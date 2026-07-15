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

  # Same guard as modules/instance: data.aws_ami.ubuntu is most_recent, so a
  # new Canonical AMI release would otherwise force-replace this box on the
  # next unrelated apply (happened 2026-07-15: box replaced -> bare Ubuntu,
  # fresh CA, every client profile dead). Replacing the box is a DELIBERATE
  # act: taint it, apply, run the openvpn playbook, re-issue all profiles.
  lifecycle {
    ignore_changes = [ami]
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

# (An aws_route53_zone_association to the MENTOR's private zone lived here
# briefly: AssociateVPCWithHostedZone on their zone is denied for every
# identity we hold — local SSO and the atlantis role both 403'd — so we run
# our own split-horizon zone instead. See aws_route53_zone.private in main.tf.)
