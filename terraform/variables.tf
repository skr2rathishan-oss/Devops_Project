# Input variables. Real values go in terraform.tfvars (not committed) or,
# for Jenkins, in the secret file credential "task-manager-tfvars".
# See terraform.tfvars.example for the expected format.

# ---------- AWS account ----------

variable "aws_profile" {
  description = "AWS CLI profile used for local runs (export AWS_PROFILE). Not used by Jenkins."
  type        = string
  default     = "task-manager"
}

variable "aws_region" {
  description = "AWS region where the instance is created"
  type        = string
  default     = "ap-southeast-2"
}

variable "aws_account_id" {
  description = "The only AWS account Terraform is allowed to run against"
  type        = string
  default     = "741796256799"

  validation {
    condition     = can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id must be a 12-digit AWS account ID."
  }
}

variable "project_name" {
  description = "Value of the Project tag on every resource created"
  type        = string
  default     = "task-manager"
}

# ---------- Existing networking (reused, not managed) ----------

variable "vpc_id" {
  description = "ID of the existing VPC"
  type        = string

  validation {
    condition     = can(regex("^vpc-[0-9a-f]{8,17}$", var.vpc_id))
    error_message = "vpc_id must look like vpc-xxxxxxxx."
  }
}

variable "subnet_id" {
  description = "ID of the existing subnet to launch into (must belong to vpc_id)"
  type        = string

  validation {
    condition     = can(regex("^subnet-[0-9a-f]{8,17}$", var.subnet_id))
    error_message = "subnet_id must look like subnet-xxxxxxxx."
  }
}

variable "security_group_ids" {
  description = "IDs of the existing security groups to attach (must belong to vpc_id)"
  type        = list(string)

  validation {
    condition = length(var.security_group_ids) > 0 && alltrue([
      for id in var.security_group_ids : can(regex("^sg-[0-9a-f]{8,17}$", id))
    ])
    error_message = "security_group_ids must contain at least one ID like sg-xxxxxxxx."
  }
}

# ---------- EC2 instance ----------

variable "ami_id" {
  description = "AMI ID to launch the instance from (must exist in aws_region). Changes after creation are ignored."
  type        = string

  validation {
    condition     = can(regex("^ami-[0-9a-f]{8,17}$", var.ami_id))
    error_message = "ami_id must look like ami-xxxxxxxx."
  }
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t3.micro"
}

variable "key_name" {
  description = "Name of the existing EC2 SSH key pair"
  type        = string
}

variable "instance_name" {
  description = "Name tag of the instance Terraform creates"
  type        = string
  default     = "taskmanager-automated"

  validation {
    condition     = length(trimspace(var.instance_name)) > 0 && length(var.instance_name) <= 255
    error_message = "instance_name must be 1-255 characters."
  }
}

variable "associate_public_ip_address" {
  description = "Give the instance a public IPv4 address (needed for SSH/HTTP from outside the VPC)"
  type        = bool
  default     = true
}

variable "require_imdsv2" {
  description = "Require IMDSv2 session tokens for the instance metadata service"
  type        = bool
  default     = true
}

# ---------- Root volume ----------

variable "root_volume_size" {
  description = "Root volume size in GiB (must be >= the AMI's root snapshot)"
  type        = number
  default     = 8

  validation {
    condition     = var.root_volume_size >= 8
    error_message = "root_volume_size must be at least 8 GiB."
  }
}

variable "root_volume_type" {
  description = "Root volume type"
  type        = string
  default     = "gp3"
}

variable "root_volume_iops" {
  description = "Root volume IOPS (gp3)"
  type        = number
  default     = 3000
}

variable "root_volume_throughput" {
  description = "Root volume throughput in MiB/s (gp3)"
  type        = number
  default     = 125
}

variable "root_volume_encrypted" {
  description = "Encrypt the root volume. Decide before the first apply: changing it later would replace the instance."
  type        = bool
  default     = false
}
