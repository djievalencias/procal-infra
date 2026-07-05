locals {
  app_region = "ap-southeast-3"

  app_tags = {
    maps = { Service = "maps" }
    dora = { Service = "dora" }
  }

  maps_env_lines = join("\n", [
    "APP=maps",
    "ENV=${var.env}",
    "AWS_REGION=${local.app_region}",
    # pull-and-restart.sh health gate: deploy fails loudly if this never 200s.
    "HEALTH_URL=http://127.0.0.1:5173/health",
    # maps server-side-fetches dora at its own nginx host. That cert is
    # self-signed (private zone, no Let's Encrypt), so Node must skip TLS
    # verify — staging-only, same posture as the iOS ATS exception.
    "DORA_INTERNAL_URL=https://${local.name_prefix}-api.private.devopsinstitute.id",
    "NODE_TLS_REJECT_UNAUTHORIZED=0",
  ])

  dora_env_lines = join("\n", [
    "APP_ENV=${var.env}",
    "MAPS_URL=https://${local.name_prefix}.private.devopsinstitute.id",
    "RDS_HOST=${module.data.db_hosts["rds"]}",
    "DB_USER=${module.data.master_usernames["rds"]}",
    "SECRET_NAME=${module.secrets.secret_arns["dora"]}",
    "DB_SSL_CA=",
    "AWS_REGION=${local.app_region}",
    "JWT_ALGORITHM=HS256",
    "JWT_EXPIRE_MINUTES=60",
    "SQS_QUEUE_URL=${module.events.queue_urls["boots-notifications"]}",
    "SNS_TOPIC_ARN=${module.events.topic_arn}",
    "OUTBOX_POLL_INTERVAL=5.0",
    # pull-and-restart.sh health gate: deploy fails loudly if this never 200s.
    "HEALTH_URL=http://127.0.0.1:8000/health",
    "BOOTSTRAP_ADMIN_EMAIL=dedrick26@dev1.idserve.net",
  ])

  maps_user_data = templatefile("${path.module}/templates/app-user-data.sh.tftpl", {
    app                = "maps"
    env                = var.env
    app_env            = local.maps_env_lines
    loki_url           = var.loki_url
    mimir_url          = var.mimir_url
    start_boot_service = false
  })

  dora_user_data = templatefile("${path.module}/templates/app-user-data.sh.tftpl", {
    app                = "dora"
    env                = var.env
    app_env            = local.dora_env_lines
    loki_url           = var.loki_url
    mimir_url          = var.mimir_url
    start_boot_service = false
  })
}

# current-sha pointer the deploy pipeline overwrites; TF only seeds it.
resource "aws_ssm_parameter" "maps_current_sha" {
  name  = "/group5-procal/${var.env}/maps/current-sha"
  type  = "String"
  value = "none"

  lifecycle {
    ignore_changes = [value]
  }
}

resource "aws_ssm_parameter" "dora_current_sha" {
  name  = "/group5-procal/${var.env}/dora/current-sha"
  type  = "String"
  value = "none"

  lifecycle {
    ignore_changes = [value]
  }
}
