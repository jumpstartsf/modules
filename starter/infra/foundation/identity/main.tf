# Google Workspace or Cloud Identity: users, groups, who is in them, and Google
# admin roles. CI signs in as the Terraform service account, without a key. On
# your own machine, GOOGLE_CREDENTIALS works too.
#   terraform init -backend-config=backend.hcl
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's modules. ?ref=v1 takes
# every 1.x release on the next plan. Your settings come from
# ../../jumpstart.yaml.

terraform {
  required_version = ">= 1.10"
  required_providers {
    googleworkspace = {
      source  = "macadmins/googleworkspace"
      version = "~> 1.5"
    }
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
  backend "s3" {}
}

# Pull requests plan without signing in to Google: CI sets this to false there.
variable "read_google" {
  description = "Read what is live in Google. false compares with the last apply."
  type        = bool
  default     = true
}

module "config" {
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/config?ref=v1"
  config_file = "${path.root}/../../jumpstart.yaml"
}

# With identity.service_account set, sign in as that account without a key.
# Otherwise the provider uses GOOGLE_CREDENTIALS.
data "google_client_config" "ci" {
  count = module.config.identity.service_account == null ? 0 : 1
}

# Must match the domain-wide delegation scopes in the Admin console.
provider "googleworkspace" {
  customer_id             = module.config.identity.customer_id
  impersonated_user_email = module.config.identity.terraform_admin
  service_account         = module.config.identity.service_account
  access_token            = one(data.google_client_config.ci[*].access_token)
  oauth_scopes = [
    "https://www.googleapis.com/auth/admin.directory.user",
    "https://www.googleapis.com/auth/admin.directory.userschema",
    "https://www.googleapis.com/auth/admin.directory.group",
    "https://www.googleapis.com/auth/apps.groups.settings",
    "https://www.googleapis.com/auth/admin.directory.rolemanagement",
  ]
}

# With existing_setup: people who already have a Google account.
import {
  for_each = module.identity.existing_users
  to       = module.identity.googleworkspace_user.this[each.key]
  id       = each.value
}

module "identity" {
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/gws-identity?ref=v1"
  google = module.config.google

  read_google = var.read_google
}

output "group_ids" {
  value = module.identity.group_ids
}
