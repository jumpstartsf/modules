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
