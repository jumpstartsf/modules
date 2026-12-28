# Wires config, cf-account, cf-app, cf-pages and cf-tunnel together for terraform test, against
# a mocked Cloudflare provider. Run from here: terraform init && terraform test

terraform {
  required_version = ">= 1.10"
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.29"
    }
  }
}

variable "config_file" {
  type = string
}

variable "functions" {
  type    = any
  default = {}
}

variable "bypass_paths" {
  type    = map(list(string))
  default = {}
}

module "config" {
  source      = "../../modules/config"
  config_file = var.config_file
}

module "cloudflare" {
  source     = "../../modules/cf-account"
  cloudflare = module.config.cloudflare
  domain     = module.config.client.domain
}

module "pages" {
  source     = "../../modules/cf-pages"
  account_id = module.config.cloudflare.account_id
  sites      = module.config.apps.sites
  zone_id    = module.cloudflare.zone_id
  # Previews sign in with the same Google login and cf-shared-* groups.
  access_idp_id    = module.cloudflare.access_idp_id
  access_group_ids = module.cloudflare.access_group_ids
  functions        = var.functions
  function_secrets = { for k in keys(var.functions) : k => { API_KEY = "test" } }
  bypass_paths     = var.bypass_paths
}

module "apps" {
  source           = "../../modules/cf-app"
  account_id       = module.config.cloudflare.account_id
  zone_id          = module.cloudflare.zone_id
  apps             = module.config.apps.cloudflare_apps
  access_idp_id    = module.cloudflare.access_idp_id
  access_group_ids = module.cloudflare.access_group_ids
}

module "tunnels" {
  source       = "../../modules/cf-tunnel"
  account_id   = module.config.cloudflare.account_id
  zone_id      = module.cloudflare.zone_id
  team         = module.config.cloudflare.team
  idp_id       = module.cloudflare.access_idp_id
  group_ids    = module.cloudflare.access_group_ids
  tunnels      = module.config.apps.tunnels
  services     = module.config.apps.tunnel_services
  alert_emails = module.config.apps.tunnel_alert_emails
}
