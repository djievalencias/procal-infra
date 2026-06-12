output "instance_profile_name" {
  description = "Instance profile name to set on the launch template / instance."
  value       = aws_iam_instance_profile.this.name
}

output "role_name" {
  description = "IAM role name."
  value       = aws_iam_role.this.name
}
