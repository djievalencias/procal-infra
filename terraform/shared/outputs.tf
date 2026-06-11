# Exported for envs/<env> to consume via terraform_remote_state.

output "vpc_id" {
  value = module.network.vpc_id
}

output "vpc_cidr" {
  value = module.network.vpc_cidr
}

output "public_subnet_ids" {
  value = module.network.public_subnet_ids
}

output "private_app_subnet_ids" {
  value = module.network.private_app_subnet_ids
}

output "private_data_subnet_ids" {
  value = module.network.private_data_subnet_ids
}

output "sg_public_alb_id" {
  value = module.network.sg_public_alb_id
}

output "sg_internal_alb_id" {
  value = module.network.sg_internal_alb_id
}

output "sg_maps_id" {
  value = module.network.sg_maps_id
}

output "sg_dora_id" {
  value = module.network.sg_dora_id
}

output "sg_dora_alb_id" {
  value = module.network.sg_dora_alb_id
}

output "sg_backpack_api_id" {
  value = module.network.sg_backpack_api_id
}

output "sg_tico_id" {
  value = module.network.sg_tico_id
}

output "sg_rds_id" {
  value = module.network.sg_rds_id
}

output "public_zone_id" {
  value = aws_route53_zone.public.zone_id
}

output "private_zone_id" {
  value = aws_route53_zone.private.zone_id
}

output "public_zone_name" {
  value = aws_route53_zone.public.name
}

output "private_zone_name" {
  value = aws_route53_zone.private.name
}

output "domain_events_topic_arn" {
  value = module.messaging.topic_arn
}

output "queue_arns" {
  value = module.messaging.queue_arns
}

output "dlq_arns" {
  value = module.messaging.dlq_arns
}

output "artifacts_bucket" {
  value = module.ci_oidc.artifacts_bucket
}

output "observability_bucket" {
  value = aws_s3_bucket.observability.id
}

output "plan_role_arn" {
  value = module.ci_oidc.plan_role_arn
}

output "apply_role_arn" {
  value = module.ci_oidc.apply_role_arn
}

output "secret_arns" {
  value = { for k, s in aws_secretsmanager_secret.shared : k => s.arn }
}
