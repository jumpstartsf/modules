# CI runners: CodeBuild-hosted GitHub Actions runners in the shared-ci
# account, for the hybrid runner package (ci.runners in jumpstart.yaml).
# With any other package this stack builds nothing. Runs after aws-org.
#   terraform init -backend-config=backend.hcl
#
# First apply: creates the GitHub connection (PENDING) and the CodeBuild
# project. Someone opens the connection in the AWS console once and installs
# the AWS Connector for GitHub app on the org (the setup guide's runner
# step), then sets ci.runners.codebuild.connected: true. The next apply makes
# the webhook, and the github stack points light jobs at CodeBuild.
#
# Member-account provider pattern: see foundation/logs/main.tf.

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
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/config?ref=v1.0.2"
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

# The shared-ci account. Without it (any package but hybrid) the provider
# stays on the management account and nothing uses it.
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
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/aws-ci-runners?ref=v1.0.2"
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

# The on-prem bridge's settings (runners/onprem/README.md): write them to
# the bridge host with  terraform output -json onprem_bridge > jumpstart-runners.json
output "onprem_bridge" {
  value = module.config.runners.onprem
}
