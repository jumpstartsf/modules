# Org-wide security services: GuardDuty in every account and allowed region,
# run from security-audit as its delegated administrator (named from the
# management account). Runs after aws-org.
#   terraform init -backend-config=backend.hcl
#
# Member-account sign-in works as in foundation/logs/main.tf.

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
    tags = merge(module.config.tags, { stack = "security" })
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
  org           = data.terraform_remote_state.aws_org.outputs
  admin_account = module.config.security.admin_account
}

provider "aws" {
  alias  = "audit"
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "security" })
  }

  dynamic "assume_role_with_web_identity" {
    for_each = var.ci_role == "" ? [] : [var.ci_role]
    content {
      role_arn                = local.org.ci_role_arns[local.admin_account][assume_role_with_web_identity.value]
      web_identity_token_file = var.oidc_token_file
      session_name            = "jumpstart-${var.ci_role}"
    }
  }

  dynamic "assume_role" {
    for_each = var.ci_role == "" ? ["break-glass"] : []
    content {
      role_arn = "arn:aws:iam::${local.org.account_ids[local.admin_account]}:role/OrganizationAccountAccessRole"
    }
  }
}

module "security_services" {
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/aws-security-services?ref=v1"
  providers = {
    aws      = aws.audit
    aws.mgmt = aws
  }
  security         = module.config.security
  management_email = module.config.aws.accounts["mgmt"].email
  tags             = merge(module.config.tags, { stack = "security" })
}

output "guardduty" {
  value = module.security_services.guardduty
}
