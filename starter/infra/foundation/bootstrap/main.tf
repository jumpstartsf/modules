# Bootstrap: the state bucket and the CI roles, in the management account.
# Every other stack's backend and CI sign-in depend on this one.
#
# First run, with the temporary admin and local state:
#   terraform init && terraform apply
# Then uncomment backend "s3" below, fill in backend.hcl, and move the state
# into the bucket it just created:
#   terraform init -backend-config=backend.hcl -migrate-state
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's public terraform repo. Bump
# ?ref= to upgrade. Every client value comes from ../../jumpstart.yaml.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
  # backend "s3" {}
}

module "config" {
  source      = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/config?ref=v1.0.0"
  config_file = "${path.root}/../../jumpstart.yaml"
}

# The state bucket's region (client.regions.state, else the primary). IAM
# and the OIDC provider are global.
provider "aws" {
  region = module.config.aws.state_region
  default_tags {
    tags = merge(module.config.tags, { stack = "bootstrap" })
  }
}

module "bootstrap" {
  source = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/aws-bootstrap?ref=v1.0.0"
  aws    = module.config.aws
  ci     = module.config.ci
  tags   = merge(module.config.tags, { stack = "bootstrap" })
}

output "state_bucket" {
  value = module.bootstrap.state_bucket
}

output "plan_role_arn" {
  value = module.bootstrap.plan_role_arn
}

output "apply_role_arn" {
  value = module.bootstrap.apply_role_arn
}
