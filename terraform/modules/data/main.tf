locals {
  name = "group5-procal-${var.env}-rds"
  tags = merge(var.tags, {
    Project     = "procal",
    Environment = var.env
  })
}

resource "aws_db_subnet_group" "this" {
  name       = "group5-procal-${var.env}-db-subnet-group"
  subnet_ids = var.subnet_ids
  tags = merge(local.tags, {
    Name = "group5-procal-${var.env}-db-subnet-group"
  })
}

resource "aws_db_parameter_group" "this" {
  name   = "${local.name}-parameter-group"
  family = "postgres${var.engine_version}"

  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  tags = local.tags
}

resource "aws_db_instance" "this" {
  identifier     = local.name
  engine         = "postgres"
  engine_version = var.engine_version
  instance_class = var.instance_class

  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = true

  multi_az = var.multi_az

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = var.security_group_ids
  parameter_group_name   = aws_db_parameter_group.this.name

  username                    = var.master_username
  manage_master_user_password = true

  backup_retention_period   = var.env == "prod" ? 14 : 7
  deletion_protection       = var.env == "prod"
  skip_final_snapshot       = var.env != "prod"
  final_snapshot_identifier = var.env == "prod" ? "${local.name}-final-snapshot" : null
  apply_immediately         = var.env != "prod"

  tags = merge(local.tags, { Name = local.name })
}

