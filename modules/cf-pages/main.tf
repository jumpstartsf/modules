# Static sites on Cloudflare Pages, built and deployed from GitHub on every
# push. The site's branch goes to production, and every other branch gets a
# preview URL. With deploys_from: release a push never goes live: a workflow
# uploads the release (wrangler pages deploy --branch <the site's branch>). Each site can have its own domain, and previews or the whole
# site can require Google sign-in.
#
# A site with Pages Functions can use D1, KV, R2, variables and secrets, in
# production only. bypass_paths lists paths that skip sign-in, for callers that
# prove themselves another way, such as signed webhooks.
#
# Install Cloudflare's "Workers & Pages" GitHub app on the org first.

locals {
  hosted    = { for k, s in var.sites : k => s if s.host != null }
  protected = { for k, s in var.sites : k => s if s.access != null }
  # What sign-in covers on each protected site.
  destinations = { for k, s in local.protected : k => concat(
    ["*.${s.project}.pages.dev"],
    s.access.protect == "all" ? compact(["${s.project}.pages.dev", s.host]) : [],
  ) }
}

resource "cloudflare_pages_project" "this" {
  for_each          = var.sites
  account_id        = var.account_id
  name              = each.value.project
  production_branch = each.value.branch

  build_config = {
    build_caching   = true
    build_command   = each.value.build_command
    destination_dir = each.value.output_dir
    root_dir        = each.value.root_dir
  }

  # Cloudflare needs the same fail_open in production and previews. Previews
  # get no bindings.
  deployment_configs = contains(keys(var.functions), each.key) ? {
    preview = {
      compatibility_date  = var.functions[each.key].compatibility_date
      compatibility_flags = var.functions[each.key].compatibility_flags
      fail_open           = true
    }
    production = {
      fail_open           = true
      compatibility_date  = var.functions[each.key].compatibility_date
      compatibility_flags = var.functions[each.key].compatibility_flags
      d1_databases        = { for k, id in var.functions[each.key].d1 : k => { id = id } }
      kv_namespaces       = { for k, id in var.functions[each.key].kv : k => { namespace_id = id } }
      r2_buckets          = { for k, name in var.functions[each.key].r2 : k => { name = name } }
      env_vars = merge(
        { for k, v in var.functions[each.key].vars : k => { type = "plain_text", value = v } },
        { for k, v in lookup(var.function_secrets, each.key, {}) : k => { type = "secret_text", value = v } },
      )
    }
  } : null

  source = {
    type = "github"
    config = {
      owner                          = each.value.owner
      repo_name                      = each.value.repo
      production_branch              = each.value.branch
      production_deployments_enabled = each.value.deploys_from != "release"
      preview_deployment_setting     = each.value.previews ? "all" : "none"
      pr_comments_enabled            = each.value.previews
    }
  }
}

resource "cloudflare_pages_domain" "this" {
  for_each     = local.hosted
  account_id   = var.account_id
  project_name = cloudflare_pages_project.this[each.key].name
  name         = each.value.host
}

# The custom domain works once this record exists.
resource "cloudflare_dns_record" "this" {
  for_each = local.hosted
  zone_id  = var.zone_id
  name     = each.value.host
  type     = "CNAME"
  content  = cloudflare_pages_project.this[each.key].subdomain
  proxied  = true
  ttl      = 1
  comment  = "Cloudflare Pages: ${each.value.project}"

  lifecycle {
    precondition {
      condition     = var.zone_id != null
      error_message = "Site ${each.key} has a host, so it needs zone_id: the zone that holds ${each.value.host}."
    }
  }
}

# ---- Access ------------------------------------------------------------------

# Paths that skip sign-in. Machine callers use the pages.dev address, which Bot
# Fight Mode doesn't cover.
locals {
  bypass = { for k, paths in var.bypass_paths : k => concat(
    contains(keys(local.hosted), k) ? [for p in paths : "${local.hosted[k].host}${p}"] : [],
    [for p in paths : "${var.sites[k].project}.pages.dev${p}"],
  ) if contains(keys(var.sites), k) && length(paths) > 0 }
}

resource "cloudflare_zero_trust_access_policy" "bypass" {
  for_each   = local.bypass
  account_id = var.account_id
  name       = "cf-shared-site-${each.key}-public-policy"
  decision   = "bypass"
  include    = [{ everyone = {} }]
}

resource "cloudflare_zero_trust_access_application" "bypass" {
  for_each     = local.bypass
  account_id   = var.account_id
  name         = "cf-shared-site-${each.key}-public-app"
  type         = "self_hosted"
  domain       = each.value[0]
  destinations = [for d in each.value : { type = "public", uri = d }]
  policies = [{
    id         = cloudflare_zero_trust_access_policy.bypass[each.key].id
    precedence = 1
  }]
}

resource "cloudflare_zero_trust_access_policy" "site" {
  for_each         = local.protected
  account_id       = var.account_id
  name             = each.value.access.policy
  decision         = "allow"
  session_duration = each.value.access.session
  include          = [for g in each.value.access.allow : { group = { id = var.access_group_ids[g] } }]
}

resource "cloudflare_zero_trust_access_application" "site" {
  for_each                  = local.protected
  account_id                = var.account_id
  name                      = each.value.access.app
  type                      = "self_hosted"
  domain                    = local.destinations[each.key][0]
  destinations              = [for d in local.destinations[each.key] : { type = "public", uri = d }]
  session_duration          = each.value.access.session
  allowed_idps              = [var.access_idp_id]
  auto_redirect_to_identity = true
  # Other websites' requests don't carry the sign-in, and scripts can't read it.
  same_site_cookie_attribute = "lax"
  http_only_cookie_attribute = true
  policies = [{
    id         = cloudflare_zero_trust_access_policy.site[each.key].id
    precedence = 1
  }]

  lifecycle {
    precondition {
      condition     = var.access_idp_id != null && alltrue([for g in each.value.access.allow : contains(keys(var.access_group_ids), g)])
      error_message = "Site ${each.key} is protected, so pass cf-account's access_idp_id and access_group_ids (with ${join(", ", each.value.access.allow)})."
    }
  }
}
