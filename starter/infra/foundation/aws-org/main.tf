# Your AWS Organization: its accounts, organizational units and guardrails.
# Runs in the management account.
#   terraform init -backend-config=backend.hcl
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

provider "aws" {
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "aws-org" })
  }
}

# Takes over the Organization the setup guide created.
data "aws_organizations_organization" "existing" {}

import {
  to = module.organization.aws_organizations_organization.this
  id = data.aws_organizations_organization.existing.id
}

# With existing_setup: environments that run in an account you already had.
import {
  for_each = module.organization.adopted_accounts
  to       = module.organization.aws_organizations_account.adopted[each.key]
  id       = each.value
}

module "organization" {
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/aws-organization?ref=v1"
  aws    = module.config.aws
  ci     = module.config.ci
  tags   = merge(module.config.tags, { stack = "aws-org" })
}

output "organization_id" {
  value = module.organization.organization_id
}

output "ci_role_arns" {
  description = "Per account: the plan and apply roles CI signs in to with GitHub OIDC."
  value       = module.organization.ci_role_arns
}

output "account_ids" {
  value = module.organization.account_ids
}

output "ou_ids" {
  value = module.organization.ou_ids
}

output "management_account_id" {
  value = module.organization.management_account_id
}

output "monitoring" {
  description = "Jumpstart's monitoring access into this org, or null when monitoring is off."
  value       = module.organization.monitoring
}

output "monitoring_template" {
  description = "The monitoring StackSet's CloudFormation template, for an account outside this org."
  value       = module.organization.monitoring_template
}
