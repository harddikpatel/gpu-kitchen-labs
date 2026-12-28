variable "aws_profile" {
  description = "AWS CLI profile of your sandbox account."
  type        = string
  default     = "default"
}

variable "region" {
  description = "AWS region for the lab."
  type        = string
  default     = "us-east-1"
}

variable "availability_zone" {
  description = "AZ for the instance. Pick the cheapest spot AZ that offers g6 (us-east-1e has none)."
  type        = string
  default     = "us-east-1b"
}

variable "lab" {
  description = "Lab id, used in names and the lab tag."
  type        = string
  default     = "lab-01"
}

variable "instance_type" {
  description = "GPU instance type."
  type        = string
  default     = "g6.xlarge"
}

variable "use_spot" {
  description = "Launch as a one-time spot instance. Set false for on-demand."
  type        = bool
  default     = true
}

variable "root_volume_gb" {
  description = "Root volume size in GiB (AMI, images, model cache)."
  type        = number
  default     = 150
}

variable "auto_shutdown_minutes" {
  description = "Instance shuts down (and terminates) this many minutes after boot. Caps cost if destroy is forgotten."
  type        = number
  default     = 240

  validation {
    condition     = var.auto_shutdown_minutes >= 30 && var.auto_shutdown_minutes <= 720
    error_message = "auto_shutdown_minutes must be between 30 and 720."
  }
}

variable "ami_ssm_parameter" {
  description = "Public SSM parameter of the Deep Learning AMI."
  type        = string
  default     = "/aws/service/deeplearning/ami/x86_64/oss-nvidia-driver-gpu-pytorch-2.9-ubuntu-24.04/latest/ami-id"
}
