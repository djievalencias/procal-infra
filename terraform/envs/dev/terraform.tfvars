env = "dev"

# Set to the bootstrap-created bucket: procal-tfstate-<acct>.
state_bucket = "procal-tfstate-000000000000"

# dev folds onto a single AZ.
app_subnet_count = 1

# RDS: single-AZ, smaller class.
rds_instance_class    = "db.t3.small"
rds_multi_az          = false
rds_allocated_storage = 20

# Wire the real value via TF_VAR_rds_master_password (CI) / Secrets Manager.
rds_master_password = "CHANGE_ME"

# Single dev box (dora + maps). No ALB, no ASG — reached over the VPN.
dev_instance_type = "t3.small"
# dev_ami_id = "ami-xxxxxxxx"   # Packer-baked dev image (dora + maps)

# Hostname → dev box private IP (diego/dev over the VPN).
api_hostname = "api-dev.procal.devopsinstitute.id"
