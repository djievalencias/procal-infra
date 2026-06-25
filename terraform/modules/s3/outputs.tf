output "bucket_id" {
  value       = aws_s3_bucket.this.id
  description = "Bucket name/id (e.g. for backend config or aws s3 cp)."
}

output "bucket_name" {
  value       = aws_s3_bucket.this.bucket
  description = "The bucket's configured name (the bucket argument; known at plan time, unlike id)."
}

output "bucket_arn" {
  value       = aws_s3_bucket.this.arn
  description = "Bucket ARN (e.g. for IAM policy Resource entries)."
}

output "bucket_domain_name" {
  value       = aws_s3_bucket.this.bucket_regional_domain_name
  description = "Regional domain name of the bucket."
}