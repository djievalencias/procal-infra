# Committed per-env config — auto-loaded by terraform (*.auto.tfvars).
# Non-secret values only; real secrets live in Secrets Manager, never here.
owner = "group5" # team tag for committed config (not per-person)
env   = "staging"

databases = {
  rds = {
    instance_class    = "db.t4g.micro"
    allocated_storage = 20
    db_name           = "dora"
  }
}

secrets = {
  dora = { description = "dora DB password + JWT secret." }
}

queues = {
  "boots-notifications" = { max_receive_count = 5 }
}
