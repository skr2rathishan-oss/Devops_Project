# Task Manager application server, provisioned by Terraform through Jenkins.
#
# This configuration CREATES and manages one new EC2 instance
# (Name tag: var.instance_name, "taskmanager-automated").
#
# Its state is stored under its own S3 key (see backend.tf). The manually
# created instance imported earlier (i-0916ecf82fe9db042) and every other
# instance in the account (for example HB Assistant) are NOT in this state,
# so this configuration cannot change, stop, replace or destroy them.
#
# Workflow (see README.md):
#   Jenkins: init -> validate -> plan (saved) -> manual approval -> apply
#            of the saved plan -> EC2 verification
#
# Repeated runs do not create duplicates: once the instance is recorded in
# the state, the plan reports "No changes" and the approval step is skipped.

locals {
  common_tags = {
    Project   = var.project_name
    ManagedBy = "terraform"
  }

  # Size (GiB) of the AMI's root snapshot. The root volume cannot be smaller.
  ami_root_snapshot_size = try(
    one([
      for m in data.aws_ami.selected.block_device_mappings :
      tonumber(m.ebs["volume_size"])
      if m.device_name == data.aws_ami.selected.root_device_name
    ]),
    null
  )
}

# ---------- Existing resources (read-only lookups) ----------
#
# Data sources only read. Terraform never creates, changes or deletes them.
# Each lookup fails the plan early if the resource does not exist in the
# selected region, or does not belong to the expected VPC.

data "aws_subnet" "existing" {
  id     = var.subnet_id
  vpc_id = var.vpc_id
}

data "aws_security_group" "existing" {
  for_each = toset(var.security_group_ids)

  id     = each.value
  vpc_id = var.vpc_id
}

data "aws_key_pair" "existing" {
  key_name = var.key_name
}

# Verifies that the AMI exists and is visible in var.aws_region.
# include_deprecated keeps an older (deprecated but still launchable) AMI
# from being reported as "not found".
data "aws_ami" "selected" {
  include_deprecated = true

  filter {
    name   = "image-id"
    values = [var.ami_id]
  }
}

data "aws_ec2_instance_type" "selected" {
  instance_type = var.instance_type
}

# ---------- EC2 instance (created and managed by Terraform) ----------

resource "aws_instance" "app_server" {
  ami                         = data.aws_ami.selected.id
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnet.existing.id
  vpc_security_group_ids      = [for sg in data.aws_security_group.existing : sg.id]
  key_name                    = data.aws_key_pair.existing.key_name
  associate_public_ip_address = var.associate_public_ip_address

  # Instance metadata service: IMDSv2 (session tokens) only, by default.
  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = var.require_imdsv2 ? "required" : "optional"
  }

  # Root disk. Review size and encryption BEFORE the first apply:
  # changing `encrypted` later forces a replacement, which the lifecycle
  # rules and the Jenkins plan guard both block.
  root_block_device {
    volume_size           = var.root_volume_size
    volume_type           = var.root_volume_type
    iops                  = var.root_volume_iops
    throughput            = var.root_volume_throughput
    encrypted             = var.root_volume_encrypted
    delete_on_termination = true
  }

  # Applied at launch (RunInstances), so the IAM policy can require them.
  volume_tags = merge(local.common_tags, {
    Name = "${var.instance_name}-root"
  })

  tags = merge(local.common_tags, {
    Name = var.instance_name
  })

  lifecycle {
    # Block any plan that would destroy (or replace) this instance.
    # To decommission it on purpose, remove this line in a reviewed commit.
    prevent_destroy = true

    # Changing the AMI forces AWS to replace the instance. Ignore it so a
    # newer AMI value can never trigger a replacement of the running server.
    ignore_changes = [ami]

    precondition {
      condition     = data.aws_ami.selected.state == "available"
      error_message = "AMI ${var.ami_id} is not in the 'available' state in ${var.aws_region}."
    }

    precondition {
      condition     = data.aws_ami.selected.root_device_type == "ebs"
      error_message = "AMI ${var.ami_id} must be EBS-backed."
    }

    precondition {
      condition = contains(
        data.aws_ec2_instance_type.selected.supported_architectures,
        data.aws_ami.selected.architecture
      )
      error_message = "AMI architecture (${data.aws_ami.selected.architecture}) is not supported by instance type ${var.instance_type}."
    }

    precondition {
      # coalesce: skip the check if the AMI does not report a snapshot size.
      condition     = var.root_volume_size >= coalesce(local.ami_root_snapshot_size, 0)
      error_message = "root_volume_size (${var.root_volume_size} GiB) is smaller than the AMI root snapshot."
    }
  }
}
