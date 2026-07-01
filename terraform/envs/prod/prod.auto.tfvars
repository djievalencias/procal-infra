# Committed per-env config — auto-loaded by terraform (*.auto.tfvars).
# Non-secret values only; real secrets live in Secrets Manager, never here.
owner = "group5" # team tag for committed config (not per-person)
env   = "prod"

databases = {
  rds = {
    instance_class          = "db.t4g.small"
    allocated_storage       = 30
    db_name                 = "dora"
    deletion_protection     = false
    skip_final_snapshot     = false
    apply_immediately       = false
    backup_retention_period = 14
  }
}

secrets = {
  dora = { description = "dora DB password + JWT secret." }
}

queues = {
  "boots-notifications" = { max_receive_count = 5 }
}
