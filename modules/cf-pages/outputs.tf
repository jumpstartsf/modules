output "urls" {
  description = "Site -> its production address: the custom host when set, otherwise <project>.pages.dev."
  value       = { for k, s in var.sites : k => "https://${coalesce(s.host, cloudflare_pages_project.this[k].subdomain)}" }
}

output "projects" {
  description = "Site -> Pages project name."
  value       = { for k, p in cloudflare_pages_project.this : k => p.name }
}
