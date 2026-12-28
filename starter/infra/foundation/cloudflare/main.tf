# Your domain on Cloudflare: TLS and security settings, dashboard members,
# Google sign-in for internal apps, the access request portal, web apps on
# Workers, static sites on Cloudflare Pages, and apps published through Cloudflare Tunnels (Jumpstart's
# docs/tunnels.md). CI signs in with CLOUDFLARE_API_TOKEN; apply also needs
# TF_VAR_google_idp_client_secret.
#   terraform init -backend-config=backend.hcl
#
# JUMPSTART_OWNER is the GitHub owner of Jumpstart's modules. ?ref=v1 takes
# every 1.x release on the next plan. Your settings come from
# ../../jumpstart.yaml.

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

# Takes over the domain you already added to Cloudflare.
data "cloudflare_zones" "existing" {
  account = { id = module.config.cloudflare.account_id }
  name    = module.config.client.domain
}

import {
  to = module.cloudflare.cloudflare_zone.this
  id = one(data.cloudflare_zones.existing.result).id
}

# With existing_setup: the settings and members jumpstart.yaml changes, so the
# plan shows what each one is now.
locals {
  zone_id = one(data.cloudflare_zones.existing.result).id
}

import {
  for_each = toset(module.cloudflare.existing.settings)
  to       = module.cloudflare.cloudflare_zone_setting.this[each.key]
  id       = "${local.zone_id}/${each.key}"
}

import {
  for_each = { for i in [0] : tostring(i) => local.zone_id if module.cloudflare.existing.dnssec }
  to       = module.cloudflare.cloudflare_zone_dnssec.this[tonumber(each.key)]
  id       = each.value
}

import {
  for_each = { for i in [0] : tostring(i) => local.zone_id if module.cloudflare.existing.bot_management }
  to       = module.cloudflare.cloudflare_bot_management.this[tonumber(each.key)]
  id       = each.value
}

import {
  for_each = module.cloudflare.existing.members
  to       = module.cloudflare.cloudflare_account_member.this[each.key]
  id       = "${module.config.cloudflare.account_id}/${each.value}"
}

# Web apps with an API and a database, on Workers (Jumpstart's
# docs/cloudflare-apps.md). This makes the Worker, its address and its database
# in every environment; deploy-web.yml puts the code there. Needs D1 Edit and
# Workers Scripts Edit on CLOUDFLARE_API_TOKEN.
module "apps" {
  source     = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/cf-app?ref=v1"
  account_id = module.config.cloudflare.account_id
  zone_id    = module.cloudflare.zone_id
  apps       = module.config.apps.cloudflare_apps

  access_idp_id    = module.cloudflare.access_idp_id
  access_group_ids = module.cloudflare.access_group_ids
}

# Static sites, built from their repo on every push. Install Cloudflare's
# GitHub app on the org first. infra/CLOUDFLARE.md says what to watch for.
module "pages" {
  source     = "git::https://github.com/JUMPSTART_OWNER/modules.git//modules/cf-pages?ref=v1"
  account_id = module.config.cloudflare.account_id
  sites      = module.config.apps.sites
  zone_id    = module.cloudflare.zone_id

  access_idp_id    = module.cloudflare.access_idp_id
  access_group_ids = module.cloudflare.access_group_ids
}

# Apps on your own machines. After the first apply, run Jumpstart's
# tunnels/install-connector.sh on each machine; token_steps says where to find
# the token.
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

output "app_urls" {
  description = "<env>/<app> -> its address on Workers."
  value       = module.apps.urls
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
