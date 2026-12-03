terraform {
  backend "s3" {
    bucket       = "task-manager-terraform-state-741796256799"
    key          = "task-manager/terraform.tfstate"
    region       = "ap-southeast-2"
    encrypt      = true
    use_lockfile = true
  }
}