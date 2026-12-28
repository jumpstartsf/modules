# Publishes apps that run on your own machines, with no open inbound ports,
# through Cloudflare Tunnels (docs/tunnels.md). Internal apps need Google
# sign-in; external ones are public. Each tunnel gets its routes and a health
# alert, and each app a DNS record.
#
# The tunnel's token never enters Terraform. Copy it from the dashboard (the
# token_steps output says where) into tunnels/install-connector.sh on each
# machine.

locals {
  enabled  = { for k, s in var.services : k => s if s.enabled }
  internal = { for k, s in local.enabled : k => s if s.internal }
  # Alerts start once a tunnel has a connected machine.
  connected = { for k, t in var.tunnels : k => t if t.connected }
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "this" {
  for_each   = var.tunnels
  account_id = var.account_id
  name       = each.value.name
  # Routes are managed here, not in a file on the machine. Cloudflare keeps the
  # secret; rotate it with tunnels/rotate.sh.
  config_src = "cloudflare"
}

# ---- Internal apps: Access ---------------------------------------------------------

resource "cloudflare_zero_trust_access_policy" "this" {
  for_each         = local.internal
  account_id       = var.account_id
  name             = each.value.policy_name
  decision         = "allow"
  session_duration = each.value.session
  include          = [for g in each.value.access_groups : { group = { id = var.group_ids[g] } }]

  lifecycle {
    precondition {
      condition     = alltrue([for g in each.value.access_groups : contains(keys(var.group_ids), g)])
      error_message = "Service ${each.key} allows ${join(", ", [for g in each.value.access_groups : g if !contains(keys(var.group_ids), g)])}, which has no Access group. Is Zero Trust sign-in set up in cf-account?"
    }
  }
}

resource "cloudflare_zero_trust_access_application" "this" {
  for_each                  = local.internal
  account_id                = var.account_id
  name                      = each.value.app_name
  type                      = "self_hosted"
  domain                    = each.value.host
  session_duration          = each.value.session
  allowed_idps              = [var.idp_id]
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
      condition     = var.idp_id != null && var.team != null
      error_message = "Service ${each.key} is internal, so it needs Zero Trust sign-in: idp_id and team."
    }
  }
}

# ---- Routes ---------------------------------------------------------------------

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "this" {
  for_each   = var.tunnels
  account_id = var.account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.this[each.key].id
  config = {
    ingress = concat(
      [for k in sort(keys(local.enabled)) : {
        hostname = local.enabled[k].host
        service  = local.enabled[k].origin
        origin_request = merge(
          local.enabled[k].origin_server_name == null ? {} : { origin_server_name = local.enabled[k].origin_server_name },
          local.enabled[k].ca_pool == null ? {} : { ca_pool = local.enabled[k].ca_pool },
          # The connector also checks the sign-in, on the machine.
          !local.enabled[k].internal ? {} : {
            access = {
              required  = true
              team_name = var.team
              aud_tag   = [cloudflare_zero_trust_access_application.this[k].aud]
            }
          },
        )
      } if local.enabled[k].tunnel == each.key],
      [{ service = "http_status:404" }],
    )
  }
}

resource "cloudflare_dns_record" "this" {
  for_each = local.enabled
  zone_id  = var.zone_id
  name     = each.value.host
  type     = "CNAME"
  content  = "${cloudflare_zero_trust_tunnel_cloudflared.this[each.value.tunnel].id}.cfargotunnel.com"
  proxied  = true
  ttl      = 1
  comment  = "Cloudflare Tunnel ${var.tunnels[each.value.tunnel].name}: ${each.key} (${each.value.internal ? "internal" : "external"})"
}

# ---- Health ------------------------------------------------------------------------

resource "cloudflare_notification_policy" "tunnel_health" {
  count       = length(local.connected) > 0 && length(var.alert_emails) > 0 ? 1 : 0
  account_id  = var.account_id
  name        = "Jumpstart tunnel health"
  description = "A connected tunnel went degraded or down: check its replicas (docs/tunnels.md)."
  alert_type  = "tunnel_health_event"
  enabled     = true
  filters = {
    tunnel_id = sort([for k in keys(local.connected) : cloudflare_zero_trust_tunnel_cloudflared.this[k].id])
  }
  mechanisms = {
    email = [for e in var.alert_emails : { id = e }]
  }
}
