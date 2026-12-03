# Terraform and AWS provider configuration.
#
# Local authentication: AWS_PROFILE environment variable.
# Jenkins authentication: AWS credentials from Jenkins Credentials Manager.
# AWS credentials must never be hardcoded.

terraform {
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
}