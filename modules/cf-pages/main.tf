# Static sites on Cloudflare Pages: one project per site in config, connected
# to its GitHub repo so Cloudflare builds and deploys every push. Pushes to
# the site's branch go to production, other branches and PRs to preview URLs.
# A site with a host also gets that custom domain and its DNS record.
#
# A site with access set (config's protect: previews or all) also gets an
# Access app, cf-shared-site-<name>-app, that signs people in with Google:
# previews covers every preview URL (*.<project>.pages.dev), all adds
# <project>.pages.dev and the custom host. The app's policy lets in the
# listed cf-shared-<role> Access groups.
#
# A site with functions (Pages Functions in the repo's functions/ folder) gets
# its production bindings here: D1 databases, KV namespaces, R2 buckets,
# plain variables and secrets. Previews get none, so a preview's API calls
# fail rather than touch production data. bypass_paths lists paths under the
# host and <project>.pages.dev that skip Access (machine callers that bring
# their own proof, such as signed webhooks), each site with its own app,
# cf-shared-site-<name>-public-app.
#
# Cloudflare can only connect a repo after its "Workers & Pages" GitHub app is
# installed on the org and the Cloudflare account is linked to GitHub, both
# once by hand (docs/runbook.md); until then creating a project fails.

locals {
  hosted    = { for k, s in var.sites : k => s if s.host != null }
  protected = { for k, s in var.sites : k => s if s.access != null }
  # What each protected site's Access app covers.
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

  # Cloudflare refuses to create a project whose production and preview
  # fail_open differ, so both are set, and previews get the same
  # compatibility settings but still no bindings.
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
      production_deployments_enabled = true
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

# Pages doesn't create the record for a custom domain; it validates the
# domain once this CNAME points at the project.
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

# Paths that skip sign-in, under the custom host and <project>.pages.dev. A
# more specific Access app wins over the site's. The pages.dev address isn't
# behind the zone's Bot Fight Mode, so machine callers (AWS SNS, a cron
# Worker) use it: Bot Fight Mode can't be skipped per path on the free plan.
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
