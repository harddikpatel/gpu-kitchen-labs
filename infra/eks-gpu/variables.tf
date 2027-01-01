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

variable "lab" {
  description = "Lab id, used in the lab tag."
  type        = string
  default     = "lab-03"
}

variable "cluster_name" {
  description = "EKS cluster name. verify-clean.sh --pre-destroy only accepts names that start with upskill."
  type        = string
  default     = "upskill-lab03"

  validation {
    condition     = startswith(var.cluster_name, "upskill")
    error_message = "cluster_name must start with upskill."
  }
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version."
  type        = string
  default     = "1.37"
}

variable "azs" {
  description = "AZs for the public subnets. All of them offer g6.xlarge; us-east-1e is left out (no g6)."
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b", "us-east-1c"]
}

variable "vpc_cidr" {
  description = "CIDR of the lab VPC."
  type        = string
  default     = "10.40.0.0/16"
}

variable "my_ip_cidr" {
  description = "Your public IP as a /32. Only this address can reach the EKS API endpoint. Find it with: curl -s https://checkip.amazonaws.com"
  type        = string

  validation {
    condition     = can(cidrhost(var.my_ip_cidr, 0)) && endswith(var.my_ip_cidr, "/32")
    error_message = "my_ip_cidr must be a single address, like 203.0.113.10/32."
  }
}

variable "lab_namespace" {
  description = "Kubernetes namespace of the lab workloads. The S3 roles are bound to service accounts in it."
  type        = string
  default     = "lab03"
}
