# Runs your light CI jobs on AWS CodeBuild instead of GitHub's runners, for
# less (ci.runners.package: hybrid; Jumpstart's docs/runners.md). With any
# other package this stack builds nothing. Runs after aws-org.
#   terraform init -backend-config=backend.hcl
#
# The first apply creates a GitHub connection that waits for you: open it in
# the AWS console, install the AWS Connector for GitHub app on your org, then
# set ci.runners.codebuild.connected: true and apply again.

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

variable "ci_role" {
  description = "Set by Jumpstart's workflows: plan or apply. Empty on a person's machine."
  type        = string
  default     = ""
  validation {
    condition     = contains(["", "plan", "apply"], var.ci_role)
    error_message = "ci_role is plan, apply or empty."
  }
}

variable "oidc_token_file" {
  description = "Set by Jumpstart's workflows: a file holding a GitHub OIDC token, renewed during the job."
  type        = string
  default     = ""
}

module "config" {
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/config?ref=v1"
  config_file = "${path.root}/../../jumpstart.yaml"
}

provider "aws" {
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "ci-runners" })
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

locals {
  org       = data.terraform_remote_state.aws_org.outputs
  codebuild = module.config.runners.codebuild
  # The account exists once aws-org has applied with the hybrid package.
  enabled = local.codebuild != null && contains(keys(local.org.account_ids), try(local.codebuild.account, "-"))
}

# The shared-ci account. Unused with any other package.
provider "aws" {
  alias  = "ci"
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "ci-runners" })
  }

  dynamic "assume_role_with_web_identity" {
    for_each = local.enabled && var.ci_role != "" ? [var.ci_role] : []
    content {
      role_arn                = local.org.ci_role_arns[local.codebuild.account][assume_role_with_web_identity.value]
      web_identity_token_file = var.oidc_token_file
      session_name            = "jumpstart-${var.ci_role}"
    }
  }

  dynamic "assume_role" {
    for_each = local.enabled && var.ci_role == "" ? ["break-glass"] : []
    content {
      role_arn = "arn:aws:iam::${local.org.account_ids[local.codebuild.account]}:role/OrganizationAccountAccessRole"
    }
  }
}

module "runners" {
  count  = local.enabled ? 1 : 0
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/aws-ci-runners?ref=v1"
  providers = {
    aws = aws.ci
  }
  runners = local.codebuild
  tags    = merge(module.config.tags, { stack = "ci-runners" })
}

output "connection_status" {
  description = "PENDING until the connection is completed in the AWS console; then set ci.runners.codebuild.connected: true."
  value       = try(module.runners[0].connection_status, null)
}

output "connection_console_url" {
  value = try(module.runners[0].connection_console_url, null)
}

output "labels" {
  value = try(module.runners[0].labels, {})
}

# Settings for runners on your own machines (Jumpstart's
# runners/onprem/README.md):
#   terraform output -json onprem_bridge > jumpstart-runners.json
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

output "onprem_bridge" {
  value = module.config.runners.onprem == null ? null : merge(module.config.runners.onprem, {
    # How the controller signs in to your GitHub access app.
    access = try(data.terraform_remote_state.github_access[0].outputs.machines["orchard"], null)
  })
}
