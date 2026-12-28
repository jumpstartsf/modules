# Everything this environment runs in AWS: the network, load balancer,
# certificate, containers, databases, caches and backups, and each service's
# address in Cloudflare. All of it comes from services, databases and caches in
# jumpstart.yaml (Jumpstart's docs/golden-paths.md), and until you list one
# there is no network either. Runs after aws-org.
#   terraform init -backend-config=backend.hcl
#
# The folder's name is the environment's, so this file is the same in each. For
# another environment, copy the folder and change the key in backend.hcl. Put
# your own resources in another file here, or in infra/services/<service>/<env>.

terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.29"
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

locals {
  env     = basename(abspath(path.root))
  org     = data.terraform_remote_state.aws_org.outputs
  account = "${local.env}-workloads"
  # The account exists once aws-org has applied with this environment.
  enabled = contains(keys(local.org.account_ids), local.account)
  tags    = merge(module.config.tags, { stack = "envs/${local.env}", env = local.env })
  # Where backups are copied to, when the scale does that.
  copy_region = try(module.config.backup.envs[local.env].copy_region, null)
}

# The management account, only to read aws-org's state.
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

# This environment's account.
provider "aws" {
  alias  = "env"
  region = module.config.aws.primary_region
  default_tags {
    tags = local.tags
  }

  dynamic "assume_role_with_web_identity" {
    for_each = local.enabled && var.ci_role != "" ? [var.ci_role] : []
    content {
      role_arn                = local.org.ci_role_arns[local.account][assume_role_with_web_identity.value]
      web_identity_token_file = var.oidc_token_file
      session_name            = "jumpstart-${var.ci_role}"
    }
  }

  dynamic "assume_role" {
    for_each = local.enabled && var.ci_role == "" ? ["break-glass"] : []
    content {
      role_arn = "arn:aws:iam::${local.org.account_ids[local.account]}:role/OrganizationAccountAccessRole"
    }
  }
}

# The same account, in the region backups are copied to.
provider "aws" {
  alias  = "dr"
  region = coalesce(local.copy_region, module.config.aws.primary_region)
  default_tags {
    tags = local.tags
  }

  dynamic "assume_role_with_web_identity" {
    for_each = local.enabled && var.ci_role != "" ? [var.ci_role] : []
    content {
      role_arn                = local.org.ci_role_arns[local.account][assume_role_with_web_identity.value]
      web_identity_token_file = var.oidc_token_file
      session_name            = "jumpstart-${var.ci_role}"
    }
  }

  dynamic "assume_role" {
    for_each = local.enabled && var.ci_role == "" ? ["break-glass"] : []
    content {
      role_arn = "arn:aws:iam::${local.org.account_ids[local.account]}:role/OrganizationAccountAccessRole"
    }
  }
}

# Signs in with CLOUDFLARE_API_TOKEN, which needs to read the zone and edit its
# DNS.
provider "cloudflare" {}

module "env" {
  count  = local.enabled ? 1 : 0
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/env-stack?ref=v1"
  providers = {
    aws        = aws.env
    aws.dr     = aws.dr
    cloudflare = cloudflare
  }
  env         = local.env
  config      = module.config
  account_ids = local.org.account_ids
  plan_only   = var.ci_role == "plan"
  tags        = local.tags
}

output "urls" {
  description = "Each service's address."
  value       = try(module.env[0].urls, {})
}

output "network" {
  description = "The network's ID, addresses and subnets, or null while nothing needs one."
  value       = try(module.env[0].network, null)
}

output "alerts_topic_arn" {
  description = "Subscribe whoever is on call to this topic. Null when the scale has no alarms."
  value       = try(module.env[0].alerts_topic_arn, null)
}

output "services" {
  value = try(module.env[0].services, {})
}

output "databases" {
  value = try(module.env[0].databases, {})
}

output "caches" {
  value = try(module.env[0].caches, {})
}

output "backup_vault" {
  value = try(module.env[0].backup_vault, null)
}
