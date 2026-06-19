resource "aws_db_subnet_group" "this" {
  name       = "${var.name_prefix}-db-subnet-group"
  subnet_ids = var.subnet_ids
  tags = merge(var.tags, {
    Name = "${var.name_prefix}-db-subnet-group"
  })
}

resource "aws_db_parameter_group" "this" {
  for_each = var.databases
  name     = "${var.name_prefix}-${each.key}-db-parameter-group"
  family   = "postgres${each.value.engine_version}"

  parameter {
    name  = "log_min_duration_statement"
    value = "1000"
  }

  tags = merge(var.tags, {
    Name = "${var.name_prefix}-${each.key}-db-parameter-group"
  })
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
  storage_encrypted     = true

  multi_az               = each.value.multi_az
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = var.security_group_ids
  parameter_group_name   = aws_db_parameter_group.this[each.key].name

  username                    = each.value.master_username
  manage_master_user_password = true

  backup_retention_period   = each.value.backup_retention_period
  deletion_protection       = each.value.deletion_protection
  skip_final_snapshot       = each.value.skip_final_snapshot
  final_snapshot_identifier = each.value.skip_final_snapshot ? null : "${var.name_prefix}-${each.key}-final-snapshot"
  apply_immediately         = each.value.apply_immediately

  tags = merge(var.tags, { Name = "${var.name_prefix}-${each.key}" })
}

