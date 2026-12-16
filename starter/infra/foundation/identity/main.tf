# Google identity: users, people groups, access groups, memberships and
# Google admin roles.
# CI signs in through Workload Identity Federation as the Terraform service
# account, which impersonates identity.terraform_admin through domain-wide
# delegation (see the runbook). Locally, GOOGLE_CREDENTIALS works too.
#   terraform init -backend-config=backend.hcl
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's public modules repo.
# ?ref=v1 takes every 1.x release on the next plan. Every client value comes from ../../jumpstart.yaml.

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

module "config" {
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/config?ref=v1"
  config_file = "${path.root}/../../jumpstart.yaml"
}

# Under Workload Identity Federation (CI) there's no key file, and the
# googleworkspace provider only acts as terraform_admin from a key file or
# from an access token plus service_account. So with identity.service_account
# set, take the ambient token here and let the provider sign the delegation
# as that account (it needs Token Creator on itself). Left null, the provider
# uses GOOGLE_CREDENTIALS, a service account key.
data "google_client_config" "ci" {
  count = module.config.identity.service_account == null ? 0 : 1
}

# The scopes must match the domain-wide delegation grant in the admin console.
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

module "identity" {
  source = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/gws-identity?ref=v1"
  google = module.config.google
}

output "group_ids" {
  value = module.identity.group_ids
}
