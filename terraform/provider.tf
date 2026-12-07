# Terraform and AWS provider configuration.
#
# Local authentication: AWS_PROFILE environment variable (aws login).
# Jenkins authentication: AWS credentials from Jenkins Credentials Manager
# (credential ID task-manager-aws), exposed as environment variables.
# AWS credentials must never be hardcoded.

terraform {
  # 1.10+ is required for S3 native state locking (use_lockfile).
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.23.0, < 7.0.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  # Refuse to run against any other AWS account, even if the wrong
  # credentials are loaded.
  allowed_account_ids = [var.aws_account_id]
}
