# Observability backend storage + DNS for the grafana box (Grafana + Loki +
# Mimir + Tempo, provisioned by ansible/roles/grafana). The three backends store
# chunks/blocks/traces in one bucket under per-component prefixes (loki/ mimir/
# tempo/), authenticated via the instance profile (see iam.tf) — no keys in config.

module "grafana_bucket" {
  source      = "../modules/s3"
  bucket_name = "${var.name_prefix}-grafana-bucket"
  versioning  = false
}

resource "aws_route53_record" "grafana" {
  zone_id = data.aws_route53_zone.private.zone_id
  type    = "A"
  ttl     = 300
  name    = "${var.name_prefix}-grafana.private.devopsinstitute.id"
  records = [module.grafana_ec2.private_ip]
}