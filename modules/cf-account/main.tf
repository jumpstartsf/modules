# A Cloudflare account set up securely: the zone and its TLS and security
# settings, dashboard members and their roles, and Zero Trust, so people sign
# in with Google to reach internal apps. Also the zone's firewall rules for
# apps published through tunnels.

locals {
  cf         = var.cloudflare
  existing   = try(var.cloudflare.existing, false)
  account_id = var.cloudflare.account_id
  zs         = var.cloudflare.zone_security
  # On once Google sign-in is configured.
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
    # Deleting the zone takes the domain's DNS, mail and sign-in down with it.
    prevent_destroy = true
  }
}

locals {
  on_off = { "true" = "on", "false" = "off" }
  # null leaves a setting as it is (docs/existing-setup.md).
  zone_settings = { for k, v in {
    ssl                      = local.zs.ssl
    min_tls_version          = local.zs.min_tls_version
    tls_1_3                  = try(local.on_off[tostring(local.zs.tls_1_3)], null)
    always_use_https         = try(local.on_off[tostring(local.zs.always_use_https)], null)
    automatic_https_rewrites = try(local.on_off[tostring(local.zs.automatic_https_rewrites)], null)
  } : k => v if v != null }
}

resource "cloudflare_zone_setting" "this" {
  for_each   = local.zone_settings
  zone_id    = cloudflare_zone.this.id
  setting_id = each.key
  value      = each.value
}

# Browsers remember HSTS for max_age. Turn it on after a week of clean HTTPS.
# Off is a value too: Cloudflare's provider leaves a setting as it is when its
# resource goes away, so HSTS would stay on.
resource "cloudflare_zone_setting" "hsts" {
  count      = local.zs.hsts == null ? 0 : 1
  zone_id    = cloudflare_zone.this.id
  setting_id = "security_header"
  value = {
    strict_transport_security = {
      enabled            = local.zs.hsts
      include_subdomains = local.zs.hsts
      max_age            = local.zs.hsts ? 31536000 : 0
      nosniff            = local.zs.hsts
      preload            = false
    }
  }
}

# Add the DS record from the output at your registrar to finish DNSSEC.
resource "cloudflare_zone_dnssec" "this" {
  count   = local.zs.dnssec == true ? 1 : 0
  zone_id = cloudflare_zone.this.id
  status  = "active"
}

# Bot Fight Mode needs enable_js.
resource "cloudflare_bot_management" "this" {
  count      = local.zs.bot_fight_mode == null ? 0 : 1
  zone_id    = cloudflare_zone.this.id
  fight_mode = local.zs.bot_fight_mode
  enable_js  = local.zs.bot_fight_mode
}

# ---- Dashboard members -----------------------------------------------------------
# One membership per person, with all their roles. New members get an email.
# The accounts in cloudflare.super_admins are left alone.

data "cloudflare_account_roles" "all" {
  account_id = local.account_id
}

# People who were on the dashboard before Jumpstart, for the stack to import.
data "cloudflare_account_members" "existing" {
  count      = local.existing ? 1 : 0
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
    # Only the apply has this secret, so plans must ignore it. To rotate it,
    # apply with -replace on this resource.
    ignore_changes = [config.client_secret]
  }
}

# A SAML app you make in the Google admin console. Works on Google Workspace
# and Cloud Identity Free.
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

# cf-shared-<role>: the members of the Google group with the same name.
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

# team-<team>: a team that a tunnel app or a site allows.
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

# Internal apps, open to the Cloudflare roles they list.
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
  # Other websites' requests don't carry the sign-in, and scripts can't read it.
  same_site_cookie_attribute = "lax"
  http_only_cookie_attribute = true
  policies = [{
    id         = cloudflare_zero_trust_access_policy.app[each.key].id
    precedence = 1
  }]
}

# The access request portal, open to every team.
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
  # Other websites' requests don't carry the sign-in, and scripts can't read it.
  same_site_cookie_attribute = "lax"
  http_only_cookie_attribute = true
  policies = [{
    id         = local.saml ? cloudflare_zero_trust_access_policy.portal_saml[0].id : cloudflare_zero_trust_access_policy.portal[0].id
    precedence = 1
  }]
}

# ---- Zone rulesets ---------------------------------------------------------------
# A zone has one ruleset per phase, so these live here.

# Rate limits for external tunnel apps.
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

# The Cloudflare Managed Ruleset, on Pro and up.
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
