output "asg_name" {
  description = "Auto Scaling group name."
  value       = aws_autoscaling_group.this.name
}

output "launch_template_id" {
  description = "Launch template id."
  value       = aws_launch_template.this.id
}

output "target_group_arn" {
  description = "Target group ARN; wire an ALB listener/rule to this."
  value       = aws_lb_target_group.this.arn
}

output "target_group_name" {
  description = "Target group name."
  value       = aws_lb_target_group.this.name
}
