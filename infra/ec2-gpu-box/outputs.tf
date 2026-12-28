output "instance_id" {
  value = aws_instance.gpu.id
}

output "availability_zone" {
  value = aws_instance.gpu.availability_zone
}

output "ami_id" {
  value = aws_instance.gpu.ami
}

output "auto_shutdown_minutes" {
  value = var.auto_shutdown_minutes
}

output "connect" {
  description = "Open a shell on the instance."
  value       = "aws ssm start-session --profile ${var.aws_profile} --region ${var.region} --target ${aws_instance.gpu.id}"
}

output "port_forward" {
  description = "Forward the vLLM port 8000 to localhost:8000."
  value       = "aws ssm start-session --profile ${var.aws_profile} --region ${var.region} --target ${aws_instance.gpu.id} --document-name AWS-StartPortForwardingSession --parameters '{\"portNumber\":[\"8000\"],\"localPortNumber\":[\"8000\"]}'"
}
