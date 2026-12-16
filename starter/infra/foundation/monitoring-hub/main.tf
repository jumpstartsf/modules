# Jumpstart's own monitoring hub (docs/monitoring.md): the OAM sink, alert bus,
# paging topic and reader role that clients' monitoring settings point at.
# Only Jumpstart's own repo applies this, with monitoring_hub.enabled in its
# jumpstart.yaml; a client never needs it. Runs after aws-org.
#   terraform init -backend-config=backend.hcl
#
# Member-account pattern from foundation/logs: state lives in the management
# account, and the hub account gets its own provider that signs in there
# directly, never through the management account's CI role.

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
  source      = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/config?ref=v1.0.0"
  config_file = "${path.root}/../../jumpstart.yaml"
}

provider "aws" {
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "monitoring-hub" })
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
  hub_account = module.config.monitoring_hub.account
}

provider "aws" {
  alias  = "hub"
  region = module.config.aws.primary_region
  default_tags {
    tags = merge(module.config.tags, { stack = "monitoring-hub" })
  }

  dynamic "assume_role_with_web_identity" {
    for_each = var.ci_role == "" ? [] : [var.ci_role]
    content {
      role_arn                = local.org.ci_role_arns[local.hub_account][assume_role_with_web_identity.value]
      web_identity_token_file = var.oidc_token_file
      session_name            = "jumpstart-${var.ci_role}"
    }
  }

  dynamic "assume_role" {
    for_each = var.ci_role == "" ? ["break-glass"] : []
    content {
      role_arn = "arn:aws:iam::${local.org.account_ids[local.hub_account]}:role/OrganizationAccountAccessRole"
    }
  }
}

module "monitoring_hub" {
  source    = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/aws-monitoring-hub?ref=v1.0.0"
  providers = { aws = aws.hub }
  hub       = module.config.monitoring_hub
  tags      = merge(module.config.tags, { stack = "monitoring-hub" })
}

# What each client puts under monitoring: in its jumpstart.yaml, with its own
# external_id from monitoring_hub.clients.
output "client_settings" {
  value = {
    jumpstart_account_id = local.org.account_ids[local.hub_account]
    sink_arns            = module.monitoring_hub.sink_arns # use the client's primary region's
    event_bus_arn        = module.monitoring_hub.event_bus_arn
  }
}

output "reader_role_arn" {
  value = module.monitoring_hub.reader_role_arn
}

output "alerts_topic_arn" {
  value = module.monitoring_hub.alerts_topic_arn
}

output "clients" {
  description = "Per client: the external ID and role names to assume."
  value       = module.monitoring_hub.clients
}
