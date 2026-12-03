# Input variables. Real values go in terraform.tfvars (not committed).
# See terraform.tfvars.example for the expected format.

# ---------- AWS account ----------

variable "aws_profile" {
  description = "AWS CLI profile used for authentication (signed in with `aws login`)"
  type        = string
  default     = "task-manager"
}

variable "aws_region" {
  description = "AWS region where the existing EC2 instance runs"
  type        = string
  default     = "ap-southeast-2"
}

# ---------- Existing networking (reused, not managed) ----------

variable "vpc_id" {
  description = "ID of the existing VPC"
  type        = string
}

variable "subnet_id" {
  description = "ID of the existing subnet the instance runs in (must belong to vpc_id)"
  type        = string
}

variable "security_group_ids" {
  description = "IDs of the existing security groups attached to the instance"
  type        = list(string)
}

# ---------- EC2 instance ----------

variable "ami_id" {
  description = "AMI ID the existing EC2 instance was launched from"
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type of the existing instance"
  type        = string
  default     = "t3.micro"
}

variable "key_name" {
  description = "Name of the existing EC2 SSH key pair used by the instance"
  type        = string
}

variable "instance_name" {
  description = "Value of the instance's Name tag (must match the real tag)"
  type        = string
}

# ---------- Root volume (must match the existing disk) ----------

variable "root_volume_size" {
  description = "Root volume size in GB"
  type        = number
  default     = 8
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
  description = "Whether the root volume is encrypted (changing this would replace the disk)"
  type        = bool
  default     = false
}
