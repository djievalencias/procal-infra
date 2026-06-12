# Exported for the env roots (staging/prod) to consume via terraform_remote_state.

# --- Network: VPC + per-env subnets ---
output "vpc_id" {
  value = module.network.vpc_id
}

output "vpc_cidr" {
  value = module.network.vpc_cidr
}

output "staging_private_subnet_ids" {
  value = module.network.staging_private_subnet_ids
}

output "prod_public_subnet_ids" {
  value = module.network.prod_public_subnet_ids
}

output "prod_private_subnet_ids" {
  value = module.network.prod_private_subnet_ids
}

# --- Network: security groups (8) ---
output "sg_prod_pubalb_id" {
  value = module.network.sg_prod_pubalb_id
}

output "sg_prod_internal_alb_id" {
  value = module.network.sg_prod_internal_alb_id
}

output "sg_prod_maps_id" {
  value = module.network.sg_prod_maps_id
}

output "sg_prod_dora_id" {
  value = module.network.sg_prod_dora_id
}

output "sg_prod_rds_id" {
  value = module.network.sg_prod_rds_id
}

output "sg_staging_maps_id" {
  value = module.network.sg_staging_maps_id
}

output "sg_staging_dora_id" {
  value = module.network.sg_staging_dora_id
}

output "sg_staging_rds_id" {
  value = module.network.sg_staging_rds_id
}

# --- Route 53 hosted zones (referenced, not created) ---
output "public_zone_id" {
  value       = data.aws_route53_zone.public.zone_id
  description = "devopsinstitute.id (public)."
}

output "public_zone_name" {
  value = data.aws_route53_zone.public.name
}

output "procal_zone_id" {
  value       = data.aws_route53_zone.procal.zone_id
  description = "procal.devopsinstitute.id (public)."
}

output "procal_zone_name" {
  value = data.aws_route53_zone.procal.name
}

output "private_zone_id" {
  value       = data.aws_route53_zone.private.zone_id
  description = "private.devopsinstitute.id (private)."
}

output "private_zone_name" {
  value = data.aws_route53_zone.private.name
}

output "dora_private_zone_id" {
  value       = data.aws_route53_zone.dora_private.zone_id
  description = "dora.procal.devopsinstitute.id (private)."
}

output "dora_private_zone_name" {
  value = data.aws_route53_zone.dora_private.name
}

# --- Shared IAM policies (attached by env instance roles) ---
output "ssm_access_policy_arn" {
  value = aws_iam_policy.ssm_access.arn
}

output "artifacts_policy_arn" {
  value = aws_iam_policy.artifacts.arn
}

# --- Secrets Manager: per-env RDS secrets (env -> arn) ---
output "secret_arns" {
  value       = { for k, s in aws_secretsmanager_secret.rds : k => s.arn }
  description = "Per-env RDS secret ARNs (staging, prod)."
}

# --- Event backbone ---
output "domain_events_topic_arn" {
  value = module.messaging.topic_arn
}

output "queue_arns" {
  value = module.messaging.queue_arns
}

output "dlq_arns" {
  value = module.messaging.dlq_arns
}

# --- Buckets ---
output "artifacts_bucket" {
  value = module.ci_oidc.artifacts_bucket
}

output "observability_bucket" {
  value = aws_s3_bucket.observability.id
}

# --- CI OIDC roles ---
output "plan_role_arn" {
  value = module.ci_oidc.plan_role_arn
}

output "apply_role_arn" {
  value = module.ci_oidc.apply_role_arn
}

# --- Ops tier (single instances) ---
output "sonarqube_dns" {
  value       = aws_route53_record.sonarqube.fqdn
  description = "Private DNS for SonarQube (set as the SONAR_HOST_URL host)."
}

output "grafana_dns" {
  value       = aws_route53_record.grafana.fqdn
  description = "Private DNS for Grafana + LGTM (reach over VPN on :3000)."
}

output "ci_runner_instance_id" {
  value       = aws_instance.ci_runner.id
  description = "In-VPC Bitbucket CI runner instance id."
}
