owner = "Dedrick" # Sherly | Valencia | Dedrick

# Self-owned VPC + OpenVPN — override only if needed:
# vpc_cidr              = "10.20.0.0/16"
# staging_vpn_cidr      = "10.8.0.0/24"   # OpenVPN client CIDR
# openvpn_instance_type = "t3.micro"
# openvpn_key_name      = "some-keypair"  # null = SSM-only access

name_prefix = "group5-procal"

# --- Atlantis ---
# Required: the mentor-owned unboundaried role Atlantis assumes to run Terraform.
atlantis_instance_profile_name = "learner-atlantis-instance-profile"
atlantis_instance_type         = "t3.small"
atlantis_version               = "0.44.0"

# Atlantis public hostname (Bitbucket must resolve + reach it). Defaults to:
atlantis_hostname = "group5-procal-atlantis.devopsinstitute.id"

atlantis_bitbucket_ip_cidrs = [
  "13.200.41.128/25",
  "13.236.8.224/28",
  "16.63.53.128/25",
  "18.136.214.96/28",
  "18.184.99.224/28",
  "18.234.32.224/28",
  "18.246.31.224/28",
  "43.202.69.0/25",
  "52.215.192.224/28",
  "104.192.136.0/21",
  "185.166.140.0/22"
]

atlantis_bitbucket_user     = "spangestu26"
atlantis_bitbucket_api_user = "spangestu26@dev1.idserve.net"
atlantis_repo_allowlist     = "bitbucket.org/academytools/procal-infra-5"