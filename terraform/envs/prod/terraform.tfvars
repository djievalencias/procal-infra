env = "prod"

# Set to the bootstrap-created Terraform state bucket.
state_bucket = "group5-procal-bucket"

# RDS: Single-AZ per Confluence.
rds_instance_class    = "db.t3.small"
rds_allocated_storage = 20

# Wire the real value via TF_VAR_rds_master_password (CI) / Secrets Manager.
rds_master_password = "CHANGE_ME"

# maps + dora ASGs: floor at 1, ceiling at 2.
services = {
  "maps" = { instance_type = "t3.small", min_size = 1, max_size = 2 }
  "dora" = { instance_type = "t3.small", min_size = 1, max_size = 2 }
}

# dora public ALB cert (must cover group5-procal-api.devopsinstitute.id).
# Request a DNS-validated cert in devopsinstitute.id before applying.
# api_certificate_arn = "arn:aws:acm:ap-southeast-3:000000000000:certificate/..."
