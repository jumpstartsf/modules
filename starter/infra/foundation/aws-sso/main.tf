# IAM Identity Center: users, access groups, permission sets, boundaries and
# assignments. Runs in the management account after aws-org, once Identity
# Center has been enabled (runbook).
#   terraform init -backend-config=backend.hcl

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
  source      = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/config?ref=v1.0.0"
  config_file = "${path.root}/../../jumpstart.yaml"
}

provider "aws" {
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "aws-sso" })
  }
}

data "aws_caller_identity" "current" {}

data "terraform_remote_state" "aws_org" {
  backend = "s3"
  config = {
    bucket = format(module.config.aws.state_bucket_format, data.aws_caller_identity.current.account_id)
    key    = "aws-org/mgmt/terraform.tfstate"
    region = module.config.aws.state_region
  }
}

module "sso" {
  source      = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/aws-sso?ref=v1.0.0"
  aws         = module.config.aws
  account_ids = data.terraform_remote_state.aws_org.outputs.account_ids
  tags        = merge(module.config.tags, { stack = "aws-sso" })
}

output "permission_set_arns" {
  value = module.sso.permission_set_arns
}
