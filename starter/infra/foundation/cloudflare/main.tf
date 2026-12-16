# Cloudflare: the zone and its TLS and security settings, dashboard members,
# Zero Trust (Google sign-in, an Access group per Cloudflare role, the
# internal apps and the access request portal), and the static sites in
# `sites` on Cloudflare Pages, deployed from GitHub. CI signs in with
# CLOUDFLARE_API_TOKEN; apply also has TF_VAR_google_idp_client_secret.
#   terraform init -backend-config=backend.hcl
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's public terraform repo. Bump
# ?ref= to upgrade. Every client value comes from ../../jumpstart.yaml.

terraform {
  required_version = ">= 1.10"
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.29"
    }
  }
  backend "s3" {}
}

variable "google_idp_client_secret" {
  description = "Secret of the Google OAuth client for Zero Trust sign-in. Apply only."
  type        = string
  default     = null
  sensitive   = true
}

module "config" {
  source      = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/config?ref=v1.0.0"
  config_file = "${path.root}/../../jumpstart.yaml"
}

provider "cloudflare" {}

module "cloudflare" {
  source                   = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/cf-account?ref=v1.0.0"
  cloudflare               = module.config.cloudflare
  domain                   = module.config.client.domain
  google_idp_client_secret = var.google_idp_client_secret
}

# Each site builds from its repo on every push. Cloudflare's GitHub app must
# be installed on the org first (runbook).
module "pages" {
  source     = "git::https://github.com/JUMPSTART_OWNER/terraform.git//modules/cf-pages?ref=v1.0.0"
  account_id = module.config.cloudflare.account_id
  sites      = module.config.apps.sites
  zone_id    = module.cloudflare.zone_id
}

output "name_servers" {
  value = module.cloudflare.name_servers
}

output "dnssec_ds" {
  value = module.cloudflare.dnssec_ds
}

output "access_portal_aud" {
  description = "Set as the access portal Worker's ACCESS_AUD."
  value       = module.cloudflare.access_portal_aud
}

output "site_urls" {
  value = module.pages.urls
}

output "saml_app" {
  description = "ACS URL, entity ID, NameID and groups for the Google SAML app that signs people in to Access."
  value       = module.cloudflare.saml_app
}
