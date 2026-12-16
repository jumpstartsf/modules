output "urls" {
  description = "Site -> its production address: the custom host when set, otherwise <project>.pages.dev."
  value       = { for k, s in var.sites : k => "https://${coalesce(s.host, cloudflare_pages_project.this[k].subdomain)}" }
}

output "projects" {
  description = "Site -> Pages project name."
  value       = { for k, p in cloudflare_pages_project.this : k => p.name }
}

output "access_apps" {
  description = "Protected site -> the hostnames its Access app covers."
  value       = local.destinations
}

output "access_app_names" {
  description = "Protected site -> its Access app's name."
  value       = { for k, a in cloudflare_zero_trust_access_application.site : k => a.name }
}

output "access_auds" {
  description = "Protected site -> its Access app's AUD tag, which the site's functions check in Cf-Access-Jwt-Assertion."
  value       = { for k, a in cloudflare_zero_trust_access_application.site : k => a.aud }
}

output "public_apps" {
  description = "Site -> the paths under its custom host and <project>.pages.dev that skip Access."
  value       = local.bypass
}
