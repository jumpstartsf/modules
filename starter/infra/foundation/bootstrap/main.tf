# The first stack: the bucket that holds Terraform's state, and the roles CI
# signs in with. Every other stack depends on it.
#
# The setup guide applies it the first time, and infra-apply.yml after that. If
# CI can't sign in any more, an admin applies it by hand:
#   terraform init -backend-config=backend.hcl && terraform apply
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's modules. ?ref=v1 takes
# every 1.x release on the next plan. Your settings come from
# ../../jumpstart.yaml.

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

# The state bucket's region (client.regions.state, else the primary).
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
