module "data" {
  source             = "../../modules/data"
  name_prefix        = local.name_prefix
  subnet_ids         = local.s.staging_private_subnet_ids
  security_group_ids = [local.s.sg_staging_rds_id]
  databases          = var.databases
}