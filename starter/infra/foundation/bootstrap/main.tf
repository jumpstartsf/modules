# Bootstrap: the state bucket and the CI roles, in the management account.
# Every other stack's backend and CI sign-in depend on this one.
#
# Jumpstart's aws.sh (run in AWS CloudShell) applies this the first time: it
# uses local state until the bucket exists, then moves the state into it.
# After that, by hand:
#   terraform init -backend-config=backend.hcl && terraform apply
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's public modules repo.
# ?ref=v1 takes every 1.x release on the next plan. Every client value comes from ../../jumpstart.yaml.

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
  backend "s3" {}
}

module "config" {
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/config?ref=v1"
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
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/aws-bootstrap?ref=v1"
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
