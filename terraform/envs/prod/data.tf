module "data" {
  source             = "../../modules/data"
  name_prefix        = local.name_prefix
  subnet_ids         = data.terraform_remote_state.shared.outputs.prod_private_subnet_ids
  security_group_ids = [data.terraform_remote_state.shared.outputs.sg_prod_rds_id]
  databases          = var.databases
  storage_encrypted  = true # prod encrypts at rest (SSE-KMS); applied via learner-atlantis-role
}

# JWT signing key for dora — generated once, lives in Terraform state (encrypted
# in S3). Taint to rotate. The app reads it from the secret via SECRET_NAME.
resource "random_password" "dora_jwt" {
  length  = 64
  special = false
}

# The dora service secret (modules/secrets owns the container). Option A: dora
# connects as the RDS master user, so the app needs only the DB password + JWT
# secret here — DB_USER / RDS_HOST / DB_NAME come from dora.env (see app.tf).
resource "aws_secretsmanager_secret_version" "dora_db" {
  secret_id = module.secrets.secret_arns["dora"]
  secret_string = jsonencode({
    DB_PASSWORD = module.data.master_passwords["rds"]
    JWT_SECRET  = random_password.dora_jwt.result
  })
}