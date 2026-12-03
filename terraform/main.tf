# Existing EC2 instance that hosts the Task Manager application.
#
# This configuration describes an instance that ALREADY EXISTS in AWS.
# Terraform must import it into the state before anything else:
#
#   1. aws login --profile task-manager
#   2. terraform init
#   3. terraform import aws_instance.app_server <existing-instance-id>
#   4. terraform plan        -> should say "No changes"
#
# Until step 3 is done, `terraform plan` shows "1 to add", which means
# Terraform would create a NEW instance. Do NOT run `terraform apply`
# before the import. If step 4 shows changes, adjust terraform.tfvars
# until it matches the real instance.

# ---------- Existing networking (read-only lookup) ----------

# Looks up the existing subnet. Filtering by vpc_id makes Terraform stop
# with an error if the subnet is not part of the expected VPC.
# A data source only reads; Terraform never creates or changes it.
data "aws_subnet" "existing" {
  id     = var.subnet_id
  vpc_id = var.vpc_id
}

# ---------- EC2 instance (imported and managed) ----------

resource "aws_instance" "app_server" {
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = data.aws_subnet.existing.id
  vpc_security_group_ids = var.security_group_ids
  key_name               = var.key_name

  # Matches the existing root disk so Terraform leaves it unchanged.
  root_block_device {
    volume_size = var.root_volume_size
    volume_type = var.root_volume_type
    iops        = var.root_volume_iops
    throughput  = var.root_volume_throughput
    encrypted   = var.root_volume_encrypted
  }

  tags = {
    Name = var.instance_name
  }

  lifecycle {
    # Block any plan that would destroy (or replace) this instance.
    prevent_destroy = true

    # Changing the AMI forces AWS to replace the instance. Ignore it so a
    # wrong or newer AMI value can never trigger a replacement.
    ignore_changes = [ami]
  }
}
