module "data" {
  source             = "../../modules/data"
  env                = var.env
  subnet_ids         = local.s.staging_private_subnet_ids
  security_group_ids = [local.s.sg_staging_rds_id]
  instance_class     = var.rds_instance_class
  multi_az           = false
  allocated_storage  = var.rds_allocated_storage
}