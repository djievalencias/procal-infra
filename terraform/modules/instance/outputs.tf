output "instance_id" {
  value       = aws_instance.this.id
  description = "EC2 instance id."
}

output "private_ip" {
  value       = aws_instance.this.private_ip
  description = "Private IP — used for the private-zone A record (edge.tf)."
}

output "name" {
  value       = local.name
  description = "Full instance name."
}