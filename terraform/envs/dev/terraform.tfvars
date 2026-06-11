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

# Smaller instances; availability floors min/max 1.
services = {
  "maps"         = { instance_type = "t3.small", min_size = 1, max_size = 2 }
  "dora"         = { instance_type = "t3.small", min_size = 1, max_size = 2 }
  "backpack-api" = { instance_type = "t3.small", min_size = 1, max_size = 2 }
  "tico"         = { instance_type = "t3.small", min_size = 1, max_size = 2 }
}

# Dedicated dora API hostname (diego iOS app) — its own public ALB.
api_hostname = "api-dev.procal.devopsinstitute.id"

# Two certs: one for the maps UI on the public ALB, one for the dora API ALB
# (must cover api_hostname above).
# acm_certificate_arn = "arn:aws:acm:ap-southeast-3:000000000000:certificate/..."  # maps UI
# api_certificate_arn = "arn:aws:acm:ap-southeast-3:000000000000:certificate/..."  # dora API
