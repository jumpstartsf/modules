# Web apps with an API and a database, on Cloudflare Workers. Each app gets, in
# every environment, a Worker at its own address and a D1 database. Any of them
# can require Google sign-in.
#
# This makes the empty Worker. Your repo's workflow puts the code in it:
# reusable-workflows' worker-build and worker-deploy, which also applies the
# database's migrations. The code, its bindings, variables and secrets belong to
# that deploy, not to Terraform.
#
# docs/cloudflare-apps.md says what such an app can't do and when to move up.

locals {
  databases = { for k, a in var.apps : k => a if a.database }
  internal  = { for k, a in var.apps : k => a if a.access != null }
}

# Deleting a database deletes its backups with it. infra-apply stops before it
# does, and changing the jurisdiction or the location replaces the database.
resource "cloudflare_d1_database" "this" {
  for_each              = local.databases
  account_id            = var.account_id
  name                  = each.value.database_name
  jurisdiction          = each.value.jurisdiction
  primary_location_hint = each.value.location
  # Cloudflare's default. Left out, every plan shows a change.
  read_replication = { mode = "disabled" }
}

resource "cloudflare_worker" "this" {
  for_each   = var.apps
  account_id = var.account_id
  name       = each.value.worker
  # Only the app's own address: a workers.dev one would skip its sign-in and
  # your domain's security settings.
  subdomain = {
    enabled          = false
    previews_enabled = false
  }
  observability = { enabled = true }

  # Each deploy sets these from the app's wrangler.jsonc.
  lifecycle {
    ignore_changes = [observability, logpush, tags, tail_consumers]
  }
}

# Cloudflare makes the DNS record and the certificate, also for a name two
# levels deep, such as web.dev.<domain>. Until the first deploy, the address
# answers with an error.
resource "cloudflare_workers_custom_domain" "this" {
  for_each   = var.apps
  account_id = var.account_id
  zone_id    = var.zone_id
  hostname   = each.value.host
  service    = cloudflare_worker.this[each.key].name

  # Internal apps are never up without their sign-in.
  depends_on = [cloudflare_zero_trust_access_application.this]
}

# ---- Sign-in -----------------------------------------------------------------

resource "cloudflare_zero_trust_access_policy" "this" {
  for_each         = local.internal
  account_id       = var.account_id
  name             = each.value.access.policy
  decision         = "allow"
  session_duration = each.value.access.session
  include          = [for g in each.value.access.allow : { group = { id = var.access_group_ids[g] } }]
}

resource "cloudflare_zero_trust_access_application" "this" {
  for_each                  = local.internal
  account_id                = var.account_id
  name                      = each.value.access.app
  type                      = "self_hosted"
  domain                    = each.value.host
  destinations              = [{ type = "public", uri = each.value.host }]
  session_duration          = each.value.access.session
  allowed_idps              = [var.access_idp_id]
  auto_redirect_to_identity = true
  # Other websites' requests don't carry the sign-in, and scripts can't read it.
  same_site_cookie_attribute = "lax"
  http_only_cookie_attribute = true
  policies = [{
    id         = cloudflare_zero_trust_access_policy.this[each.key].id
    precedence = 1
  }]

  lifecycle {
    precondition {
      condition     = var.access_idp_id != null && alltrue([for g in each.value.access.allow : contains(keys(var.access_group_ids), g)])
      error_message = "${each.key} is internal, so pass cf-account's access_idp_id and access_group_ids (with ${join(", ", each.value.access.allow)})."
    }
  }
}

# The health check skips sign-in, so a deploy and an uptime check can call it.
resource "cloudflare_zero_trust_access_policy" "health" {
  for_each   = local.internal
  account_id = var.account_id
  name       = "cf-${each.value.env}-${each.value.name}-health-policy"
  decision   = "bypass"
  include    = [{ everyone = {} }]
}

resource "cloudflare_zero_trust_access_application" "health" {
  for_each     = local.internal
  account_id   = var.account_id
  name         = "cf-${each.value.env}-${each.value.name}-health-app"
  type         = "self_hosted"
  domain       = "${each.value.host}${each.value.health_check}"
  destinations = [{ type = "public", uri = "${each.value.host}${each.value.health_check}" }]
  policies = [{
    id         = cloudflare_zero_trust_access_policy.health[each.key].id
    precedence = 1
  }]
}
