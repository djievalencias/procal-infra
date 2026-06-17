env = "staging"

# Set to the bootstrap-created Terraform state bucket.
state_bucket = "group5-procal-bucket"

# Two single boxes (maps + dora). No ALB, no ASG — reached over the VPN.
maps_instance_type = "t3.small"
dora_instance_type = "t3.small"
# AMIs default to /group5-procal/staging/ami/{maps,dora} (published by bake-amis).
# Uncomment to pin a specific image instead:
# maps_ami_id = "ami-xxxxxxxx"
# dora_ami_id = "ami-xxxxxxxx"

# RDS: Single-AZ, smaller class.
rds_instance_class    = "db.t3.small"
rds_allocated_storage = 20
# Master password is RDS-managed (manage_master_user_password) — nothing to set here.
