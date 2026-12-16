# Apps on the client's own machines, published through Cloudflare Tunnels
# with no inbound ports (docs/tunnels.md). Per tunnel: the tunnel itself,
# its routes (one ingress rule per app, then a 404 for anything else), and a
# health alert once it is connected. Per app: a proxied DNS record to the
# tunnel and, for an internal app, an Access app and policy for its Google
# groups, which cloudflared on the machine checks again.
#
# The tunnel's secret is left to Cloudflare and the token is never read, so
# neither is in Terraform state. A person copies the token from the
# dashboard (the token_steps output) into tunnels/install-connector.sh on
# each machine. The zone's rate limits for external apps live in cf-account,
# which owns the zone's rulesets.

locals {
  enabled  = { for k, s in var.services : k => s if s.enabled }
  internal = { for k, s in local.enabled : k => s if s.internal }
  # Tunnels with a running replica page on health changes.
  connected = { for k, t in var.tunnels : k => t if t.connected }
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "this" {
  for_each   = var.tunnels
  account_id = var.account_id
  name       = each.value.name
  # Routes come from the API (cloudflared_config below), not a file on the
  # machine. No tunnel_secret: Cloudflare generates it, and it stays out of
  # state. Rotate it with tunnels/rotate.sh.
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
          # cloudflared on the machine drops any request without a valid
          # Access token for this app, whatever happens at the edge.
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
