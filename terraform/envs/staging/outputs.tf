output "rds_endpoint" {
  value       = module.data.db_endpoints["rds"]
  description = "Staging RDS endpoint"
}

output "boots_queue_url" {
  value       = module.events.queue_urls["boots-notifications"]
  description = "The URL of dora's and boot's SQS queue."
}

output "boots_queue_arn" {
  value       = module.events.queue_arns["boots-notifications"]
  description = "The ARN of dora's and boot's SQS queue."
}

output "domain_events_topic_arn" {
  value       = module.events.topic_arn
  description = "The ARN of dora's and boot's SNS topic."
}

output "dora_secret_arn" {
  value       = module.secrets.secret_arns["dora"]
  description = "The ARN of dora's RDS credentials secret."
}

output "dora_secret_read_policy_arn" {
  value       = module.secrets.read_policy_arns["dora"]
  description = "The ARN of the IAM policy granting read access to dora's secrets."
}