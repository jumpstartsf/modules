# Your GitHub access app: one GitHub app that you own, and the small functions in
# front of it. Its private key is in AWS KMS here in the management account, and
# nobody can copy it. Each job gets only its part of what the app can do, so no
# GitHub key is stored in GitHub (github.com/jumpstartsf/github-access-app).
#
# The first apply adds a page that creates the app: the setup_url output. An owner
# of your GitHub organization opens it once. The next apply removes the page. To
# make the app by hand instead, set setup_page = false and follow that repo's README.
#
# Runs after bootstrap, and before the github stack, which signs in through it.
#   terraform init -backend-config=backend.hcl

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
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
    tags = merge(module.config.tags, { stack = "github-access" })
  }
}

# The SIEM add-on runs in the account that keeps your logs. Until aws-org has made that
# account, there is nothing to let in.
data "aws_organizations_organization" "this" {
  count = module.config.ci.github_access.siem_role == null ? 0 : 1
}

locals {
  # With features.security.siem: its collector gets a token that reads who is in your
  # organization, its apps and its branch rules, without code, and has your app's webhook
  # sent to it.
  log_accounts = [for a in try(data.aws_organizations_organization.this[0].non_master_accounts, []) : a.id if a.email == module.config.aws.accounts[module.config.logs.account].email]
  for_siem     = { for name in ["read_security", "set_webhook"] : name => { accounts = [for id in local.log_accounts : "arn:aws:iam::${id}:role/${module.config.ci.github_access.siem_role}"] } if length(local.log_accounts) > 0 }

  # With cloudflare.access_portal: the page where people ask for access files their requests
  # through this. It gets no token, and signs in with its certificate.
  for_portal = { for name, f in { request_access = { machines = module.config.ci.github_access.portal } } : name => f if length(f.machines) > 0 }

  # With jumpstart.read_github: Jumpstart gets a token that can only read, and asks for
  # jobs that wait too long for your machines to move to GitHub's runners.
  for_jumpstart = { for name in ["read_activity", "move_waiting_jobs"] : name => { partners = module.config.ci.github_access.readers } if length(module.config.ci.github_access.readers) > 0 }

  # Only with machines of your own that run CI jobs (ci.runners.onprem). Each adds its
  # own runners, for its pools' labels, and gets no token that changes anything.
  for_machines = { for name, f in { add_runner = {
    machines = module.config.ci.github_access.machines
    labels   = module.config.ci.github_access.machine_labels
  } } : name => f if length(f.machines) > 0 }
}

module "access" {
  source = "git::https://github.com/JUMPSTART_OWNER/github-access-app.git//module?ref=v1"

  name   = module.config.ci.github_access.name
  github = { org = module.config.github.org }
  # An alarm goes off when anyone but Terraform's applies changes the functions or the key.
  deployers = [module.config.ci.apply_role]
  functions = merge({
    # Terraform's plans read GitHub, and its applies on main change it.
    read_settings   = { callers = [module.config.ci.plan_role] }
    change_settings = { callers = [module.config.ci.apply_role] }
    # Access requests, cleanups and reviews. Also Jumpstart's upkeep, once you set
    # jumpstart.open_pull_requests. Neither gets a token or can merge.
    open_pull_request = {
      jobs     = module.config.ci.github_access.access_subjects
      partners = module.config.ci.github_access.partners
    }
    # The release workflow of each repo where a tag releases something.
    tag_release = { jobs = module.config.ci.github_access.release_subjects }
  }, local.for_jumpstart, local.for_machines, local.for_siem, local.for_portal)
}

output "setup_url" {
  description = "Where an owner of your GitHub organization creates and installs the app. Gone once there is one."
  value       = module.access.setup_url
}

output "app_id" {
  description = "The app's ID, once it exists. The github stack lets only this app create release tags."
  value       = module.access.app_id
}

output "functions" {
  description = "What to call for each function."
  value       = module.access.functions
}

output "machines" {
  description = "What each of your own machines passes to --access. Not a secret: it works only with the machine's key."
  value       = module.access.machines
}

output "portal" {
  description = "The access portal's ACCESS_APP setting. Not a secret: it works only with the portal's key."
  value       = try(module.access.machines["access-portal"], null)
}

output "partner_role" {
  description = "The role Jumpstart's upkeep opens pull requests with, when you let it."
  value       = module.access.partner_role
}

output "not_ready" {
  description = "Whether the app was still missing when this was last applied."
  value       = module.access.not_ready
}
