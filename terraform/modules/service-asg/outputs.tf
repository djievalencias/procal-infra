# The contract edge.tf consumes: it attaches target_group_arn to the ALB
# listener/rule, and may reference asg_name for ops.

output "target_group_arn" {
  value       = aws_lb_target_group.this.arn
  description = "Attach to the ALB listener/rule in edge.tf so the ALB routes here."
}

output "asg_name" {
  value       = aws_autoscaling_group.this.name
  description = "ASG name."
}

output "launch_template_id" {
  value       = aws_launch_template.this.id
  description = "Launch template id."
}
