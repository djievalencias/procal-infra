output "instance_profile_name" {
  value       = aws_iam_instance_profile.this.name
  description = "Set as iam_instance_profile on an aws_instance (name form)."
}

output "instance_profile_arn" {
  value       = aws_iam_instance_profile.this.arn
  description = "Instance profile ARN — launch templates reference the profile by ARN."
}

output "role_name" {
  value       = aws_iam_role.this.name
  description = "Role name — to attach further policies (aws_iam_role_policy_attachment.role)."
}

output "role_arn" {
  value       = aws_iam_role.this.arn
  description = "Role ARN — use where this role is named as a principal (SQS/KMS/S3 resource policies)."
}
