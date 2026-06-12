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

# dora API host cert. OPTIONAL: the existing ISSUED group5-procal.devopsinstitute.id
# cert (data.aws_acm_certificate.maps, the listener default) is a SAN cert that
# already covers group5-procal-api.devopsinstitute.id, so the api host serves a
# valid cert with this left empty. Only set it to attach a SEPARATE SNI cert.
# api_certificate_arn = "arn:aws:acm:ap-southeast-3:092201262369:certificate/2682e043-0929-4472-ad98-f4f02fd00395"
