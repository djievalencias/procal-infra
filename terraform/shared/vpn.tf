module "openvpn_iam" {
  source      = "../modules/instance-iam"
  name_prefix = var.name_prefix
  service     = "openvpn"
  policy_arns = { ssm = aws_iam_policy.ssm_access.arn }
}

module "openvpn_ec2" {
  source                      = "../modules/instance"
  name_prefix                 = var.name_prefix
  service                     = "openvpn"
  subnet_id                   = module.network.mgmt_public_subnet_id
  security_group_ids          = [module.network.sg_openvpn_id]
  instance_profile_name       = module.openvpn_iam.instance_profile_name
  instance_type               = var.openvpn_instance_type
  key_name                    = var.openvpn_key_name
  root_volume_size            = 20
  associate_public_ip_address = true
  source_dest_check           = false
  tags                        = { Service = "openvpn" }
}

resource "aws_eip" "openvpn" {
  domain = "vpc"
  tags   = { Name = "${var.name_prefix}-openvpn-eip" }
}

resource "aws_eip_association" "openvpn" {
  instance_id   = module.openvpn_ec2.instance_id
  allocation_id = aws_eip.openvpn.id
}

resource "aws_route" "vpn_clients_staging" {
  route_table_id         = module.network.staging_private_route_table_id
  destination_cidr_block = var.staging_vpn_cidr
  network_interface_id   = module.openvpn_ec2.primary_network_interface_id
}

resource "aws_route" "vpn_clients_prod" {
  route_table_id         = module.network.prod_private_route_table_id
  destination_cidr_block = var.staging_vpn_cidr
  network_interface_id   = module.openvpn_ec2.primary_network_interface_id
}

# Demo note: replacement procedure is documented in CLAUDE.md (Network / VPN).
