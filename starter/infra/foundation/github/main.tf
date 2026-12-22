# GitHub org: settings, teams and members, owners, the repos in github.repos
# and who can reach them, the default-branch and release-tag rulesets, and
# each repo's deployment environments with their variables (the AWS account
# and region each one deploys to; account IDs come from the aws-org stack's
# state, so apply this after aws-org).
# CI signs in as the Terraform GitHub App through GITHUB_APP_ID,
# GITHUB_APP_INSTALLATION_ID and GITHUB_APP_PEM_FILE (the key itself); pull
# request plans use the read-only app.
#   terraform init -backend-config=backend.hcl
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's public modules repo.
# ?ref=v1 takes every 1.x release on the next plan. Every client value comes from ../../jumpstart.yaml.
# The code repo and its two repository variables exist before this stack
# first runs; the import blocks below take them over.

terraform {
  required_version = ">= 1.10"
  required_providers {
    github = {
      source  = "integrations/github"
      version = "~> 6.13"
    }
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

provider "github" {
  owner = module.config.github.org
  app_auth {} # from the GITHUB_APP_* environment variables
}

# Only to read the aws-org stack's account IDs from the state bucket.
provider "aws" {
  region = module.config.aws.primary_region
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

# The code repo exists before this stack does, and so do its
# AWS_MGMT_ACCOUNT_ID and AWS_REGION variables: CI's first runs need them
# before this stack can set them (the setup guide's config step creates them,
# or the runbook's step 3 by hand). Take them over; once they're in state,
# these blocks do nothing.
locals {
  code_repo = split("/", module.config.ci.repo)[1]
}

import {
  for_each = toset([local.code_repo])
  to       = module.github.github_repository.this[each.key]
  id       = each.key
}

import {
  for_each = { for n in ["AWS_MGMT_ACCOUNT_ID", "AWS_REGION"] : "${local.code_repo}/${n}" => "${local.code_repo}:${n}" }
  to       = module.github.github_actions_variable.this[each.key]
  id       = each.value
}

# IAM Identity Center's sign-in page, for `dev login`. Nothing until it is on.
data "aws_ssoadmin_instances" "this" {}

locals {
  sso_instance = try(split("/", tolist(data.aws_ssoadmin_instances.this.arns)[0])[1], null)
}

module "github" {
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/gh-org?ref=v1"
  github      = module.config.github
  account_ids = data.terraform_remote_state.aws_org.outputs.account_ids
  repo_variables = local.sso_instance == null ? {} : { (local.code_repo) = {
    AWS_SSO_START_URL = "https://${local.sso_instance}.portal.${module.config.aws.primary_region}.app.aws"
  } }
}

output "repos" {
  value = module.github.repos
}

output "variables" {
  value = module.github.variables
}

# The commands that set up each machine under ci.runners.onprem.machines
# (runners/docker/README.md in Jumpstart's modules).
output "runner_machines" {
  value = try(module.config.runners.onprem.machines, {})
}
