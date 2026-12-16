output "tunnel_ids" {
  description = "Tunnel name (config key) -> tunnel ID."
  value       = { for k, t in cloudflare_zero_trust_tunnel_cloudflared.this : k => t.id }
}

output "token_steps" {
  description = "Where a person copies each tunnel's token for tunnels/install-connector.sh. Terraform never reads the token."
  value = { for k, t in cloudflare_zero_trust_tunnel_cloudflared.this : k => (
    "https://one.dash.cloudflare.com/${var.account_id}/networks/tunnels: open ${t.name} (${t.id}), then Install connector, and copy the token from the command shown"
  ) }
}

output "urls" {
  description = "Service name -> its https:// address."
  value       = { for k, s in local.enabled : k => "https://${s.host}" }
}

output "access_auds" {
  description = "Internal service -> its Access application's audience tag, for apps that verify the Cf-Access-Jwt-Assertion header themselves."
  value       = { for k, a in cloudflare_zero_trust_access_application.this : k => a.aud }
}

output "routes" {
  description = "Tunnel -> its ingress rules in order (hostname, origin, whether cloudflared checks Access), ending with the 404 catch-all."
  value = { for k, c in cloudflare_zero_trust_tunnel_cloudflared_config.this : k => [
    for r in c.config.ingress : {
      hostname = r.hostname
      service  = r.service
      access   = try(r.origin_request.access.required, false) == true
    }
  ] }
}

output "secret_in_state" {
  description = "Whether any tunnel secret is in Terraform state. Always false: Cloudflare keeps it."
  value       = anytrue([for t in cloudflare_zero_trust_tunnel_cloudflared.this : t.tunnel_secret != null])
}

output "health_alert" {
  description = "Whether the tunnel health alert exists (a connected tunnel and someone to email)."
  value       = length(cloudflare_notification_policy.tunnel_health) > 0
}
