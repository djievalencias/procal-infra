output "instance_id" {
  value       = aws_instance.this.id
  description = "EC2 instance id."
}

output "private_ip" {
  value       = aws_instance.this.private_ip
  description = "Private IP — used for the private-zone A record (edge.tf)."
}

output "public_ip" {
  value       = aws_instance.this.public_ip
  description = "Public IP (empty for private instances) — for a public A record."
}

output "name" {
  value       = local.name
  description = "Full instance name."
}

output "availability_zone" {
  value       = aws_instance.this.availability_zone
  description = "Availability zone of the instance."
}