output "queue_urls" {
  value       = { for k, q in aws_sqs_queue.main : k => q.id }
  description = "Map of queue name -> SQS queue URL."
}

output "queue_arns" {
  value       = { for k, q in aws_sqs_queue.main : k => q.arn }
  description = "Map of queue name -> SQS queue ARN."
}

output "dlq_arn" {
  value       = { for k, q in aws_sqs_queue.dlq : k => q.arn }
  description = "Map of queue name -> SQS dead letter queue ARN."
}

output "topic_arn" {
  value       = aws_sns_topic.domain_events.arn
  description = "SNS domain events topic ARN."
}
