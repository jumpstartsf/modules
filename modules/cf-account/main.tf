# Cloudflare: the zone and its security settings, dashboard members and their
# roles, and Zero Trust: Google sign-in (a Google SAML app, or an OAuth
# client), an Access group per Cloudflare role that checks the Google group of
# the same name at sign-in (and per team a tunnel app allows), the internal
# apps behind Access, and the access request portal. Also the zone's
# rulesets: rate limits for external tunnel apps and, on paid plans, the
# Cloudflare Managed Ruleset.

locals {
  cf         = var.cloudflare
  account_id = var.cloudflare.account_id
  zs         = var.cloudflare.zone_security
  # Zero Trust signs in with the Google SAML app or OAuth client in config.
  zero_trust = var.cloudflare.zero_trust && var.cloudflare.sign_in != null
  saml       = local.zero_trust && var.cloudflare.sign_in == "saml"
  oauth      = local.zero_trust && var.cloudflare.sign_in == "oauth"
  idp_id = (
    local.saml ? cloudflare_zero_trust_access_identity_provider.google_saml[0].id
    : local.oauth ? cloudflare_zero_trust_access_identity_provider.google[0].id : null
  )
  group_ids = merge(
    { for k, g in cloudflare_zero_trust_access_group.this : k => g.id },
    { for k, g in cloudflare_zero_trust_access_group.saml : k => g.id },
    { for k, g in cloudflare_zero_trust_access_group.team : k => g.id },
    { for k, g in cloudflare_zero_trust_access_group.team_saml : k => g.id },
  )
}

# ---- Zone ----------------------------------------------------------------------

resource "cloudflare_zone" "this" {
  account = { id = local.account_id }
  name    = var.domain
  type    = "full"

  lifecycle {
    # Deleting the zone takes the domain's DNS, mail and Access down with it.
    prevent_destroy = true
  }
}

resource "cloudflare_zone_setting" "this" {
  for_each = {
    ssl                      = local.zs.ssl
    min_tls_version          = local.zs.min_tls_version
    tls_1_3                  = local.zs.tls_1_3 ? "on" : "off"
    always_use_https         = local.zs.always_use_https ? "on" : "off"
    automatic_https_rewrites = local.zs.automatic_https_rewrites ? "on" : "off"
  }
  zone_id    = cloudflare_zone.this.id
  setting_id = each.key
  value      = each.value
}

# HSTS is hard to undo: browsers remember it for max_age. Turn it on after a
# week of clean HTTPS traffic.
resource "cloudflare_zone_setting" "hsts" {
  count      = local.zs.hsts ? 1 : 0
  zone_id    = cloudflare_zone.this.id
  setting_id = "security_header"
  value = {
    strict_transport_security = {
      enabled            = true
      include_subdomains = true
      max_age            = 31536000
      nosniff            = true
      preload            = false
    }
  }
}

# The DS record this outputs goes to the registrar once; until then DNSSEC
# stays pending.
resource "cloudflare_zone_dnssec" "this" {
  count   = local.zs.dnssec ? 1 : 0
  zone_id = cloudflare_zone.this.id
  status  = "active"
}

# Bot Fight Mode needs the JavaScript detections on: Cloudflare refuses
# fight_mode = true while enable_js is false ("cannot enable Fight_Mode while
# EnableJS is disabled"), and a new zone starts with it off.
resource "cloudflare_bot_management" "this" {
  zone_id    = cloudflare_zone.this.id
  fight_mode = local.zs.bot_fight_mode
  enable_js  = local.zs.bot_fight_mode
}

# ---- Dashboard members -----------------------------------------------------------
# One membership per person, holding the account roles of every Cloudflare
# role they have. New members get an invitation by email. The super admins in
# cloudflare.super_admins are never managed here.

data "cloudflare_account_roles" "all" {
  account_id = local.account_id
}

locals {
  role_ids = { for r in data.cloudflare_account_roles.all.result : r.name => r.id }
}

resource "cloudflare_account_member" "this" {
  for_each   = local.cf.members
  account_id = local.account_id
  email      = each.key
  roles      = [for name in each.value : local.role_ids[name] if contains(keys(local.role_ids), name)]

  lifecycle {
    precondition {
      condition     = alltrue([for name in each.value : contains(keys(local.role_ids), name)])
      error_message = "Cloudflare has no account role named ${join(" or ", [for n in each.value : n if !contains(keys(local.role_ids), n)])}. Check cloudflare.roles against the account's role list."
    }
  }
}

# ---- Zero Trust --------------------------------------------------------------------

resource "cloudflare_zero_trust_access_identity_provider" "google" {
  count      = local.oauth ? 1 : 0
  account_id = local.account_id
  name       = "Google Workspace"
  type       = "google-apps"
  config = {
    client_id     = local.cf.google_idp_client_id
    client_secret = var.google_idp_client_secret
    apps_domain   = var.domain
  }

  lifecycle {
    # Only apply has the secret (the infra environment's
    # GOOGLE_IDP_CLIENT_SECRET); pull request plans don't, and mustn't show a
    # change for it. To rotate it, apply with -replace on this resource.
    ignore_changes = [config.client_secret]
  }
}

# The Google SAML app, made by hand in the Google admin console (Google has no
# API for it). It sends the user's primary email as the NameID and their
# groups in the "groups" attribute; Access trusts the app's signing
# certificate. Works on Google Workspace and Cloud Identity Free.
resource "cloudflare_zero_trust_access_identity_provider" "google_saml" {
  count      = local.saml ? 1 : 0
  account_id = local.account_id
  name       = "Google (SAML)"
  type       = "saml"
  config = {
    sso_target_url       = local.cf.google_saml.sso_url
    issuer_url           = local.cf.google_saml.entity_id
    idp_public_certs     = [trimspace(local.cf.google_saml.certificate)] # Cloudflare drops the trailing newline
    email_attribute_name = "email"
    attributes           = ["email", "groups"]
    sign_request         = false
  }
}

# cf-shared-<role>: whoever is in the Google group of the same name when they
# sign in. With OAuth, Access looks the group up in Google's directory; with
# SAML, it reads the group's name from the assertion.
resource "cloudflare_zero_trust_access_group" "this" {
  for_each   = local.oauth ? local.cf.groups : {}
  account_id = local.account_id
  name       = each.key
  include = [{
    gsuite = {
      email                = each.value.email
      identity_provider_id = local.idp_id
    }
  }]
}

resource "cloudflare_zero_trust_access_group" "saml" {
  for_each   = local.saml ? local.cf.groups : {}
  account_id = local.account_id
  name       = each.key
  include = [{
    saml = {
      attribute_name       = "groups"
      attribute_value      = each.key
      identity_provider_id = local.idp_id
    }
  }]
}

# team-<team>: the people group of a team a tunnel app allows (cf-tunnel).
resource "cloudflare_zero_trust_access_group" "team" {
  for_each   = local.oauth ? local.cf.team_groups : {}
  account_id = local.account_id
  name       = each.key
  include = [{
    gsuite = {
      email                = each.value.email
      identity_provider_id = local.idp_id
    }
  }]
}

resource "cloudflare_zero_trust_access_group" "team_saml" {
  for_each   = local.saml ? local.cf.team_groups : {}
  account_id = local.account_id
  name       = each.key
  include = [{
    saml = {
      attribute_name       = "groups"
      attribute_value      = each.key
      identity_provider_id = local.idp_id
    }
  }]
}

# Internal apps: cf-shared-<name>-app, allowing the listed Cloudflare roles.
resource "cloudflare_zero_trust_access_policy" "app" {
  for_each         = local.zero_trust ? local.cf.apps : {}
  account_id       = local.account_id
  name             = "cf-shared-${each.key}-policy"
  decision         = "allow"
  session_duration = each.value.session
  include          = [for g in each.value.allow : { group = { id = local.group_ids[g] } }]
}

resource "cloudflare_zero_trust_access_application" "app" {
  for_each                  = local.zero_trust ? local.cf.apps : {}
  account_id                = local.account_id
  name                      = "cf-shared-${each.key}-app"
  type                      = "self_hosted"
  domain                    = each.value.host
  session_duration          = each.value.session
  allowed_idps              = [local.idp_id]
  auto_redirect_to_identity = true
  policies = [{
    id         = cloudflare_zero_trust_access_policy.app[each.key].id
    precedence = 1
  }]
}

# The access request portal: anyone in a team-* Google group. The Worker
# checks the Access token's audience against the AUD this outputs.
resource "cloudflare_zero_trust_access_policy" "portal" {
  count            = local.oauth && local.cf.portal != null ? 1 : 0
  account_id       = local.account_id
  name             = "cf-shared-access-portal-policy"
  decision         = "allow"
  session_duration = local.cf.portal.session
  include = [for email in local.cf.portal.allow : {
    gsuite = {
      email                = email
      identity_provider_id = local.idp_id
    }
  }]
}

resource "cloudflare_zero_trust_access_policy" "portal_saml" {
  count            = local.saml && local.cf.portal != null ? 1 : 0
  account_id       = local.account_id
  name             = "cf-shared-access-portal-policy"
  decision         = "allow"
  session_duration = local.cf.portal.session
  include = [for g in local.cf.portal.allow_groups : {
    saml = {
      attribute_name       = "groups"
      attribute_value      = g
      identity_provider_id = local.idp_id
    }
  }]
}

resource "cloudflare_zero_trust_access_application" "portal" {
  count                     = local.zero_trust && local.cf.portal != null ? 1 : 0
  account_id                = local.account_id
  name                      = "cf-shared-access-portal-app"
  type                      = "self_hosted"
  domain                    = local.cf.portal.host
  session_duration          = local.cf.portal.session
  allowed_idps              = [local.idp_id]
  auto_redirect_to_identity = true
  policies = [{
    id         = local.saml ? cloudflare_zero_trust_access_policy.portal_saml[0].id : cloudflare_zero_trust_access_policy.portal[0].id
    precedence = 1
  }]
}

# ---- Zone rulesets ---------------------------------------------------------------
# A zone has one entry ruleset per phase, so these live here, not in each
# golden path. The rules come from the config module.

# Rate limits for external tunnel apps. Free: one zone-wide rule on the path;
# Pro and Business: one per app by host (config's rate_limits).
resource "cloudflare_ruleset" "ratelimit" {
  count   = length(local.cf.rate_limits) > 0 ? 1 : 0
  zone_id = cloudflare_zone.this.id
  name    = "Jumpstart rate limits"
  kind    = "zone"
  phase   = "http_ratelimit"
  rules = [for r in local.cf.rate_limits : {
    ref         = r.ref
    description = r.description
    expression  = r.expression
    action      = "block"
    ratelimit = {
      characteristics     = ["ip.src", "cf.colo.id"]
      period              = r.period
      requests_per_period = r.requests
      mitigation_timeout  = r.timeout
    }
  }]
}

# The Cloudflare Managed Ruleset, on Pro and up once an external tunnel app
# exists. Free zones get the Free Managed Ruleset from Cloudflare by default.
resource "cloudflare_ruleset" "managed_waf" {
  count   = local.cf.managed_waf ? 1 : 0
  zone_id = cloudflare_zone.this.id
  name    = "Jumpstart managed WAF"
  kind    = "zone"
  phase   = "http_request_firewall_managed"
  rules = [{
    ref         = "cloudflare-managed-ruleset"
    description = "Cloudflare Managed Ruleset"
    expression  = "true"
    action      = "execute"
    action_parameters = {
      id = "efb7b8c949ac4650a09736fc376e9aee"
    }
  }]
}
