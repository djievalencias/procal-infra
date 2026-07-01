resource "aws_db_subnet_group" "this" {
  name       = "${var.name_prefix}-db-subnet-group"
  subnet_ids = var.subnet_ids
  tags = merge(var.tags, {
    Name = "${var.name_prefix}-db-subnet-group"
  })
}

resource "aws_db_parameter_group" "this" {
  for_each = var.databases
  name     = "${var.name_prefix}-${each.key}-pg"
  family   = "postgres${each.value.engine_version}"

  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-${each.key}-pg"
  })
}

# Generated master password, used when manage_master_user_password = false.
# RDS forbids / @ " and spaces in the master password.
resource "random_password" "this" {
  for_each         = var.databases
  length           = 24
  special          = true
  override_special = "!#$%^&*()-_=+"
  min_special      = 2
  min_upper        = 2
  min_lower        = 2
  min_numeric      = 2
}

resource "aws_db_instance" "this" {
  for_each       = var.databases
  identifier     = "${var.name_prefix}-${each.key}"
  engine         = "postgres"
  engine_version = each.value.engine_version
  instance_class = each.value.instance_class

  allocated_storage     = each.value.allocated_storage
  max_allocated_storage = each.value.max_allocated_storage
  storage_type          = "gp3"
  storage_encrypted     = var.storage_encrypted

  multi_az               = each.value.multi_az
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = var.security_group_ids
  parameter_group_name   = aws_db_parameter_group.this[each.key].name

  username = each.value.master_username
  # null (not false) when self-managing: the two attributes ConflictWith each
  # other in config, and false still counts as "set".
  manage_master_user_password = var.manage_master_user_password ? true : null
  password                    = var.manage_master_user_password ? null : random_password.this[each.key].result

  # Optional application database created at instance creation (null = none, RDS
  # keeps only the built-in postgres db). Changing this on a live instance forces
  # a replace — safe here since instances are created fresh.
  db_name = each.value.db_name

  backup_retention_period   = each.value.backup_retention_period
  deletion_protection       = each.value.deletion_protection
  skip_final_snapshot       = each.value.skip_final_snapshot
  final_snapshot_identifier = each.value.skip_final_snapshot ? null : "${var.name_prefix}-${each.key}-final-snapshot"
  apply_immediately         = each.value.apply_immediately

  tags = merge(var.tags, { Name = "${var.name_prefix}-${each.key}" })
}

# The generated password is exposed via outputs so the env root can write it
# (plus host/port) into the per-service secret owned by modules/secrets — one
# secret per service instead of a separate RDS-only secret.

