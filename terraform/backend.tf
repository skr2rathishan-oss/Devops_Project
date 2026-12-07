# Remote state for the Jenkins-provisioned instance ("taskmanager-automated").
#
# This key is deliberately SEPARATE from the original state:
#
#   task-manager/terraform.tfstate            <- original state of the manually
#                                                created, imported instance
#                                                (i-0916ecf82fe9db042). Kept as is.
#   task-manager/automated/terraform.tfstate  <- this configuration
#
# When switching an existing working directory to this key, always run
#
#   terraform init -reconfigure
#
# and NEVER `terraform init -migrate-state`: migrating would copy the imported
# instance into this state and Terraform would then try to manage it.
#
# use_lockfile = true stores a lock object next to the state
# (terraform.tfstate.tflock) so two runs cannot change the state at once.
terraform {
  backend "s3" {
    bucket       = "task-manager-terraform-state-741796256799"
    key          = "task-manager/automated/terraform.tfstate"
    region       = "ap-southeast-2"
    encrypt      = true
    use_lockfile = true
  }
}
