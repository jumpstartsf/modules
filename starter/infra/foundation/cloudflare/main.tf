# Cloudflare: the zone and its TLS and security settings, dashboard members,
# Zero Trust (Google sign-in, an Access group per Cloudflare role, the
# internal apps and the access request portal), the static sites in `sites`
# on Cloudflare Pages, deployed from GitHub, and the Cloudflare Tunnels in
# `tunnels` with the type: tunnel services they publish (docs/tunnels.md). CI signs in with
# CLOUDFLARE_API_TOKEN; apply also has TF_VAR_google_idp_client_secret.
#   terraform init -backend-config=backend.hcl
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's public modules repo.
# ?ref=v1 takes every 1.x release on the next plan. Every client value comes from ../../jumpstart.yaml.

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
  source      = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/config?ref=v1"
  config_file = "${path.root}/../../jumpstart.yaml"
}

provider "cloudflare" {}

module "cloudflare" {
  source                   = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/cf-account?ref=v1"
  cloudflare               = module.config.cloudflare
  domain                   = module.config.client.domain
  google_idp_client_secret = var.google_idp_client_secret
}

# The zone already exists: the guide has you add the domain to Cloudflare
# first, and the tokens can't create zones. Adopt it on the first apply.
data "cloudflare_zones" "existing" {
  account = { id = module.config.cloudflare.account_id }
  name    = module.config.client.domain
}

import {
  to = module.cloudflare.cloudflare_zone.this
  id = one(data.cloudflare_zones.existing.result).id
}

# Each site builds from its repo on every push. Cloudflare's GitHub app must
# be installed on the org first (runbook). Preview URLs sign in with Google
# through Access, like the internal apps (sites.<name>.protect).
module "pages" {
  source     = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/cf-pages?ref=v1"
  account_id = module.config.cloudflare.account_id
  sites      = module.config.apps.sites
  zone_id    = module.cloudflare.zone_id

  access_idp_id    = module.cloudflare.access_idp_id
  access_group_ids = module.cloudflare.access_group_ids
}

# Apps on your own machines, through a Cloudflare Tunnel per site. After the
# first apply, run tunnels/install-connector.sh on each machine with the token
# token_steps points to.
module "tunnels" {
  source       = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/cf-tunnel?ref=v1"
  account_id   = module.config.cloudflare.account_id
  zone_id      = module.cloudflare.zone_id
  team         = module.config.cloudflare.team
  idp_id       = module.cloudflare.access_idp_id
  group_ids    = module.cloudflare.access_group_ids
  tunnels      = module.config.apps.tunnels
  services     = module.config.apps.tunnel_services
  alert_emails = module.config.apps.tunnel_alert_emails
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

output "tunnel_token_steps" {
  description = "Where to copy each tunnel's token for tunnels/install-connector.sh. Terraform never reads it."
  value       = module.tunnels.token_steps
}

output "tunnel_urls" {
  value = module.tunnels.urls
}
