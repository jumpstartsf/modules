output "urls" {
  description = "<env>/<name> -> its address."
  value       = { for k, a in var.apps : k => "https://${cloudflare_workers_custom_domain.this[k].hostname}" }
}

output "workers" {
  description = "<env>/<name> -> its Worker's name, which worker-deploy uploads to."
  value       = { for k, w in cloudflare_worker.this : k => w.name }
}

output "databases" {
  description = "<env>/<name> -> its D1 database's name and ID."
  value       = { for k, d in cloudflare_d1_database.this : k => { name = d.name, id = d.id } }
}

output "access_auds" {
  description = "Internal app -> its Access app's AUD tag, for an app that checks Cf-Access-Jwt-Assertion to learn who is signed in."
  value       = { for k, a in cloudflare_zero_trust_access_application.this : k => a.aud }
}

output "health_checks" {
  description = "Internal app -> the address that skips sign-in."
  value       = { for k, a in cloudflare_zero_trust_access_application.health : k => a.domain }
}
