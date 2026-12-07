output "instance_id" {
  description = "ID of the Terraform-managed EC2 instance"
  value       = aws_instance.app_server.id
}

output "instance_name" {
  description = "Name tag of the Terraform-managed EC2 instance"
  value       = aws_instance.app_server.tags["Name"]
}

output "instance_public_ip" {
  description = "Public IP address (changes after stop/start unless an Elastic IP is used)"
  value       = aws_instance.app_server.public_ip
}

output "instance_public_dns" {
  description = "Public DNS name of the instance"
  value       = aws_instance.app_server.public_dns
}

output "instance_private_ip" {
  description = "Private IP address of the instance inside the VPC"
  value       = aws_instance.app_server.private_ip
}

output "availability_zone" {
  description = "Availability Zone the instance runs in"
  value       = aws_instance.app_server.availability_zone
}
