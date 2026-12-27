# Who can sign in to AWS and what they can do: users, access groups and
# permission sets in IAM Identity Center. Runs in the management account, after
# aws-org and once Identity Center is enabled.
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
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/config?ref=v1"
  config_file = "${path.root}/../../jumpstart.yaml"
}

provider "aws" {
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "aws-sso" })
  }
}

data "aws_caller_identity" "current" {}

# With existing_setup, the first pull request plans this stack before aws-org is
# applied, so there are no account IDs to read yet.
data "aws_s3_objects" "aws_org" {
  count  = module.config.existing_setup ? 1 : 0
  bucket = format(module.config.aws.state_bucket_format, data.aws_caller_identity.current.account_id)
  prefix = "aws-org/mgmt/terraform.tfstate"
}

data "terraform_remote_state" "aws_org" {
  count   = module.config.existing_setup && !contains(flatten(data.aws_s3_objects.aws_org[*].keys), "aws-org/mgmt/terraform.tfstate") ? 0 : 1
  backend = "s3"
  config = {
    bucket = format(module.config.aws.state_bucket_format, data.aws_caller_identity.current.account_id)
    key    = "aws-org/mgmt/terraform.tfstate"
    region = module.config.aws.state_region
  }
}

# With existing_setup: people who already sign in to AWS.
import {
  for_each = module.sso.existing_users
  to       = module.sso.aws_identitystore_user.this[each.key]
  id       = each.value
}

module "sso" {
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/aws-sso?ref=v1"
  aws         = module.config.aws
  account_ids = merge([for s in data.terraform_remote_state.aws_org : s.outputs.account_ids]...)
  tags        = merge(module.config.tags, { stack = "aws-sso" })
}

output "permission_set_arns" {
  value = module.sso.permission_set_arns
}
