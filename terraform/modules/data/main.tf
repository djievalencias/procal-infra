# modules/data — ONE Postgres RDS instance per env (database-per-service).
#
# The MASTER password is RDS-managed (manage_master_user_password): AWS generates
# it, stores it in an AWS-owned Secrets Manager secret (rds!db-<id>), and rotates
# it automatically. It is NEVER in tfvars or tfstate. Output as master_user_secret_arn.
#
# NOTE: Terraform creates only the instance. The per-service logical databases
# and roles (dora, sonarqube) are created by a POST-APPLY SQL bootstrap step that
# connects as master (creds read from the managed secret) and sets each service
# role's password from its own out-of-band secret — not by Terraform.
# Multi-AZ is prod-only (var.multi_az); single-AZ in staging.

locals {
  name = "group5-procal-${var.env}-rds"
  tags = merge(var.tags, {
    Project     = "procal"
    Environment = var.env
    Service     = "rds"
    ManagedBy   = "terraform"
  })
}

resource "aws_db_subnet_group" "this" {
  name       = "group5-procal-${var.env}-db-subnet-group"
  subnet_ids = var.subnet_ids
  tags       = merge(local.tags, { Name = "group5-procal-${var.env}-db-subnet-group" })
}

resource "aws_db_parameter_group" "this" {
  name   = "${local.name}-pg"
  family = "postgres${var.engine_version}"

  parameter {
    name  = "log_min_duration_statement"
    value = "1000" # log slow queries (>1s)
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

  # Database-per-service: the logical DBs (dora/sonarqube) + roles are
  # created by the post-apply SQL bootstrap step, so we do NOT set db_name here.

  backup_retention_period   = var.env == "prod" ? 14 : 7
  deletion_protection       = var.env == "prod"
  skip_final_snapshot       = var.env != "prod"
  final_snapshot_identifier = var.env == "prod" ? "${local.name}-final" : null

  apply_immediately = var.env != "prod"

  tags = merge(local.tags, { Name = local.name })
}
