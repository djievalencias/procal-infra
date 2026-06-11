output "topic_arn" {
  description = "ARN of the procal-domain-events SNS topic."
  value       = aws_sns_topic.domain_events.arn
}

output "queue_urls" {
  description = "Map of consumer name -> main queue URL."
  value       = { for k, q in aws_sqs_queue.main : k => q.id }
}

output "queue_arns" {
  description = "Map of consumer name -> main queue ARN (for Lambda event source mappings)."
  value       = { for k, q in aws_sqs_queue.main : k => q.arn }
}

output "dlq_arns" {
  description = "Map of consumer name -> DLQ ARN (for DLQ-depth alarms)."
  value       = { for k, q in aws_sqs_queue.dlq : k => q.arn }
}
