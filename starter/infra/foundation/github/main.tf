# Your GitHub organization: settings, teams and members, repos and who can
# reach them, the rules that protect main and release tags, and each repo's
# deployment environments. Apply it after aws-org and github-access. CI signs in
# with a token from your GitHub access app (foundation/github-access), and on your
# own machine the provider takes one from GITHUB_TOKEN.
#   terraform init -backend-config=backend.hcl
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's modules. ?ref= names the
# release this runs. Your settings come from ../../jumpstart.yaml.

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
  # Only your GitHub access app creates release tags.
  release_app_id = local.access_app_id
}

provider "github" {
  owner = module.config.github.org # signs in with GITHUB_TOKEN
}

# Only to read other stacks' state.
provider "aws" {
  region = module.config.aws.primary_region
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

# The app's ID, once the app exists.
data "aws_s3_objects" "github_access" {
  bucket = format(module.config.aws.state_bucket_format, data.aws_caller_identity.current.account_id)
  prefix = "github-access/mgmt/terraform.tfstate"
}

data "terraform_remote_state" "github_access" {
  count   = contains(data.aws_s3_objects.github_access.keys, "github-access/mgmt/terraform.tfstate") ? 1 : 0
  backend = "s3"
  config = {
    bucket = format(module.config.aws.state_bucket_format, data.aws_caller_identity.current.account_id)
    key    = "github-access/mgmt/terraform.tfstate"
    region = module.config.aws.state_region
  }
}

locals {
  access_app_id = try(data.terraform_remote_state.github_access[0].outputs.app_id, null)
}

# Takes over the repo and the two variables that CI's first runs needed.
locals {
  code_repo   = split("/", module.config.ci.repo)[1]
  account_ids = merge([for s in data.terraform_remote_state.aws_org : s.outputs.account_ids]...)
}

import {
  for_each = merge(module.github.existing.repos, { (local.code_repo) = local.code_repo })
  to       = module.github.github_repository.this[each.key]
  id       = each.value
}

# With existing_setup: what your organization already has, so the plan shows
# what would change in it.
import {
  for_each = module.github.existing.org_settings
  to       = module.github.github_organization_settings.this[tonumber(each.key)]
  id       = each.value
}

import {
  for_each = module.github.existing.members
  to       = module.github.github_membership.this[each.key]
  id       = each.value
}

import {
  for_each = module.github.existing.environments
  to       = module.github.github_repository_environment.this[each.key]
  id       = each.value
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
  account_ids = local.account_ids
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

# The commands that set up each of your own machines as a runner (Jumpstart's
# runners/docker/README.md). AWS makes a machine's line for --access when the
# github-access stack applies its certificate.
output "runner_machines" {
  value = { for name, m in try(module.config.runners.onprem.machines, {}) : name => merge(m, {
    run = replace(m.run, "<access>", try(data.terraform_remote_state.github_access[0].outputs.machines[name], "<access>"))
  }) }
}
