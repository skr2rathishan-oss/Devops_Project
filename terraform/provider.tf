# Terraform and AWS provider configuration.
#
# AWS credentials are NOT stored here. The provider uses the named AWS CLI
# profile (var.aws_profile). Sign in before running Terraform with:
#
#   aws login --profile task-manager
#
# AWS provider v6.23.0 is the first release built on the AWS SDK version
# that understands `aws login` credentials (login_session in ~/.aws/config),
# so older versions are not allowed.

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.23.0, < 7.0.0"
    }
  }
}

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile
}
