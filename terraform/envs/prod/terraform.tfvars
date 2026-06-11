env = "prod"

# Set to the bootstrap-created bucket: procal-tfstate-<acct>.
state_bucket = "procal-tfstate-000000000000"

# prod spans both AZs.
app_subnet_count = 2

# RDS: Multi-AZ, larger class.
rds_instance_class    = "db.m5.large"
rds_multi_az          = true
rds_allocated_storage = 100

# Wire the real value via TF_VAR_rds_master_password (CI) / Secrets Manager.
rds_master_password = "CHANGE_ME"

# Larger instances. maps + dora floor at 2 (across both AZs, zero-downtime
# rolling deploys); backpack-api + tico scale on demand from 1.
services = {
  "maps"         = { instance_type = "m5.large", min_size = 2, max_size = 4 }
  "dora"         = { instance_type = "m5.large", min_size = 2, max_size = 4 }
  "backpack-api" = { instance_type = "m5.large", min_size = 1, max_size = 3 }
  "tico"         = { instance_type = "m5.large", min_size = 1, max_size = 3 }
}

# Dedicated dora API hostname (diego iOS app) — its own public ALB.
api_hostname = "api.procal.devopsinstitute.id"

# Two certs: one for the maps UI on the public ALB, one for the dora API ALB
# (must cover api_hostname above).
# acm_certificate_arn = "arn:aws:acm:ap-southeast-3:000000000000:certificate/..."  # maps UI
# api_certificate_arn = "arn:aws:acm:ap-southeast-3:000000000000:certificate/..."  # dora API
