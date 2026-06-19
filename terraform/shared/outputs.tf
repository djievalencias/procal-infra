# Integration contract — consumed by the env roots via terraform_remote_state.
# P2/P3: read these as data.terraform_remote_state.shared.outputs.<name>.

# --- network (module.network) ---
output "vpc_id" { value = module.network.vpc_id }
output "vpc_cidr" { value = module.network.vpc_cidr }
output "staging_private_subnet_ids" { value = module.network.staging_private_subnet_ids }
output "prod_public_subnet_ids" { value = module.network.prod_public_subnet_ids }
output "prod_private_subnet_ids" { value = module.network.prod_private_subnet_ids }
output "sg_prod_pubalb_id" { value = module.network.sg_prod_pubalb_id }
output "sg_prod_internal_alb_id" { value = module.network.sg_prod_internal_alb_id }
output "sg_prod_maps_id" { value = module.network.sg_prod_maps_id }
output "sg_prod_dora_id" { value = module.network.sg_prod_dora_id }
output "sg_prod_rds_id" { value = module.network.sg_prod_rds_id }
output "sg_staging_maps_id" { value = module.network.sg_staging_maps_id }
output "sg_staging_dora_id" { value = module.network.sg_staging_dora_id }
output "sg_staging_rds_id" { value = module.network.sg_staging_rds_id }

# --- Route53 zones (referenced) ---
output "public_zone_id" { value = data.aws_route53_zone.public.zone_id }
output "procal_zone_id" { value = data.aws_route53_zone.procal.zone_id }
output "private_zone_id" { value = data.aws_route53_zone.private.zone_id }

# --- ACM (referenced) ---
output "maps_certificate_arn" { value = data.aws_acm_certificate.maps.arn }

output "ssm_access_policy_arn" {
  value       = aws_iam_policy.ssm_access.arn
  description = "Shared SSM-core policy — attach to every instance role."
}

output "s3_read_policy_arns" {
  value       = { for k, p in aws_iam_policy.s3_read : k => p.arn }
  description = "Per-service s3-read policy ARNs (scoped to <svc>/* in the artifacts bucket)."
}
