output "rds_endpoint" {
  value       = module.data.db_endpoint
  description = "Staging RDS endpoint"
}

output "boots_queue_url" {
  value       = module.events.queue_url
  description = "The URL of dora's and boot's SQS queue."
}

output "boots_queue_arn" {
  value       = module.events.queue_arn
  description = "The ARN of dora's and boot's SQS queue."
}

output "domain_events_topic_arn" {
  value       = module.events.topic_arn
  description = "The ARN of dora's and boot's SNS topic."
}