# App wiring for the Ansible/Packer deploy model (staging).
#
# Each maps/dora instance is tagged project/service/env (lowercase) so the
# Ansible dynamic inventory (ansible/inventory/aws_ec2.yml) + SSM tag-targeting
# find it, and its user_data seeds the per-env config files the deploy roles use.
# It also owns a /group5-procal/<env>/<app>/current-sha SSM parameter — the
# deploy pipeline overwrites .value (pull-and-restart.sh), so we ignore_changes.

locals {
  app_region = "ap-southeast-3"

  # Inventory + SSM-targeting tags. AWS tag keys are case-sensitive — these are
  # the exact lowercase keys aws_ec2.yml filters on (do NOT rely on the capital
  # Project from default_tags).
  app_tags = {
    maps = { project = "procal", service = "maps", env = var.env }
    dora = { project = "procal", service = "dora", env = var.env }
  }

  # maps runtime env — minimal.
  maps_env_lines = join("\n", [
    "APP=maps",
    "ENV=${var.env}",
    "AWS_REGION=${local.app_region}",
  ])

  # dora runtime env — keys from dora-learner-5/.env.example. Values come from
  # module.data / module.secrets / module.events where they exist; sensible
  # literals otherwise.
  dora_env_lines = join("\n", [
    "APP_ENV=${var.env}",
    "MAPS_URL=https://${local.name_prefix}.private.devopsinstitute.id",
    "RDS_HOST=${module.data.db_hosts["rds"]}",
    # Option A: dora connects as the RDS master user (no dedicated dora role).
    "DB_USER=${module.data.master_usernames["rds"]}",
    # Point the app at OUR secret (group5-procal-<env>-dora-sm), overriding its
    # mentor-secret default. GetSecretValue accepts an ARN as the SecretId.
    "SECRET_NAME=${module.secrets.secret_arns["dora"]}",
    # Empty = dora connects without client-side TLS verification (avoids the
    # FileNotFoundError crash when the CA path is absent). To enable verify-full,
    # bake the public RDS global-bundle.pem into the AMI and set this to its path.
    "DB_SSL_CA=",
    "AWS_REGION=${local.app_region}",
    "JWT_ALGORITHM=HS256",
    "JWT_EXPIRE_MINUTES=60",
    "SQS_QUEUE_URL=${module.events.queue_urls["boots-notifications"]}",
    "SNS_TOPIC_ARN=${module.events.topic_arn}",
    "OUTBOX_POLL_INTERVAL=5.0",
    # Protected self-healing admin: this user is (re)elevated to admin on every
    # dora startup and can't be demoted/deleted via the API. Must be a real login
    # email — the app only elevates an existing user, it never creates one.
    "BOOTSTRAP_ADMIN_EMAIL=dedrick26@dev1.idserve.net",
  ])

  maps_user_data = templatefile("${path.module}/templates/app-user-data.sh.tftpl", {
    app                = "maps"
    env                = var.env
    app_env            = local.maps_env_lines
    loki_url           = var.loki_url
    mimir_url          = var.mimir_url
    start_boot_service = false # staging is configured by the Ansible push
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
