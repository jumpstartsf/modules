# Org logs: the archive and network log buckets in the log account
# (security-logs if the client has one, otherwise security-audit) and the
# org CloudTrail in the management account. Runs after aws-org.
#   terraform init -backend-config=backend.hcl
#
# This is the pattern for every stack that reaches a member account. The
# default provider is the management account, where state lives. Each member
# account gets its own provider that signs in there directly:
#   - in CI, with the GitHub OIDC token as that account's
#     aws-<scope>-terraform-<plan|apply>-role (Jumpstart's workflows set
#     ci_role and oidc_token_file);
#   - on a person's machine, through OrganizationAccountAccessRole from their
#     management-account session (break-glass only; CI applies).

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
    tags = merge(module.config.tags, { stack = "logs" })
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
  org         = data.terraform_remote_state.aws_org.outputs
  log_account = module.config.logs.account
}

provider "aws" {
  alias  = "log"
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "logs" })
  }

  dynamic "assume_role_with_web_identity" {
    for_each = var.ci_role == "" ? [] : [var.ci_role]
    content {
      role_arn                = local.org.ci_role_arns[local.log_account][assume_role_with_web_identity.value]
      web_identity_token_file = var.oidc_token_file
      session_name            = "jumpstart-${var.ci_role}"
    }
  }

  dynamic "assume_role" {
    for_each = var.ci_role == "" ? ["break-glass"] : []
    content {
      role_arn = "arn:aws:iam::${local.org.account_ids[local.log_account]}:role/OrganizationAccountAccessRole"
    }
  }
}

module "log_archive" {
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/aws-log-archive?ref=v1"
  providers = {
    aws      = aws.log
    aws.mgmt = aws
  }
  logs                 = module.config.logs
  aws                  = module.config.aws
  org_id               = local.org.organization_id
  workload_account_ids = sort([for k, id in local.org.account_ids : id if endswith(k, "-workloads")])
  tags                 = merge(module.config.tags, { stack = "logs" })
}

output "archive_bucket" {
  value = module.log_archive.archive_bucket
}

output "network_bucket" {
  value = module.log_archive.network_bucket
}

# The SOC 2 evidence locker (modules' docs/soc2.md), or null when it is off.
output "evidence_bucket" {
  value = module.log_archive.evidence_bucket
}

output "evidence_role_arn" {
  value = module.log_archive.evidence_role_arn
}

output "evidence_reader_role_arn" {
  value = module.log_archive.evidence_reader_role_arn
}
