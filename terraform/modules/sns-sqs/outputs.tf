output "queue_url" {
  value       = aws_sqs_queue.main.id
  description = "The URL of dora's and boot's SQS queue."
}

output "queue_arn" {
  value       = aws_sqs_queue.main.arn
  description = "The ARN of dora's and boot's SQS queue."
}

output "dlq_arn" {
  value       = aws_sqs_queue.dlq.arn
  description = "The ARN of dora's and boot's SQS dead letter queue."
}

output "topic_arn" {
  value       = aws_sns_topic.domain_events.arn
  description = "The ARN of dora's and boot's SNS topic."
}
