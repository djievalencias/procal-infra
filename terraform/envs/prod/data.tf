module "data" {
  source             = "../../modules/data"
  name_prefix        = local.name_prefix
  subnet_ids         = data.terraform_remote_state.shared.outputs.prod_private_subnet_ids
  security_group_ids = [data.terraform_remote_state.shared.outputs.sg_prod_rds_id]
  databases          = var.databases
  storage_encrypted  = true # prod encrypts at rest (SSE-KMS); applied via learner-atlantis-role
}

# DB master credentials → the dora service secret (modules/secrets owns the
# container). The master password isn't RDS/KMS-managed, so it's stored here for
# the app to read; dora's instance role already has read access to this secret.
resource "aws_secretsmanager_secret_version" "dora_db" {
  secret_id = module.secrets.secret_arns["dora"]
  secret_string = jsonencode({
    username = module.data.master_usernames["rds"]
    password = module.data.master_passwords["rds"]
    host     = module.data.db_hosts["rds"]
    port     = module.data.db_ports["rds"]
    engine   = "postgres"
    dbname   = "postgres"
  })
}