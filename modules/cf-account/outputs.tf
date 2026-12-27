output "zone_id" {
  value = cloudflare_zone.this.id
}

output "name_servers" {
  description = "Set these at the registrar."
  value       = cloudflare_zone.this.name_servers
}

output "dnssec_ds" {
  description = "The DS record for the registrar, once DNSSEC is on."
  value       = try(cloudflare_zone_dnssec.this[0].ds, null)
}

output "access_group_ids" {
  description = "Access group name -> ID."
  value       = local.group_ids
}

output "access_portal_aud" {
  description = "The portal Access application's audience tag: the Worker's ACCESS_AUD."
  value       = try(cloudflare_zero_trust_access_application.portal[0].aud, null)
}

output "saml_app" {
  description = "What the Google SAML app for Access is set up with: ACS URL, entity ID, NameID and the groups to send. Null until cloudflare.team is set."
  value       = local.cf.saml_app
}

output "access_idp_id" {
  description = "The Google identity provider Access signs people in with; null until Zero Trust has a Google sign-in."
  value       = local.idp_id
}

output "rate_limit_rules" {
  description = "How many rules the zone's rate limiting ruleset holds (0: none)."
  value       = try(length(cloudflare_ruleset.ratelimit[0].rules), 0)
}

output "managed_waf" {
  description = "Whether the Cloudflare Managed Ruleset runs on the zone."
  value       = length(cloudflare_ruleset.managed_waf) > 0
}

output "existing" {
  description = "What was there before Jumpstart, for the stack to import: the zone settings the config sets, and members by email -> membership ID. Empty without existing_setup."
  value = {
    settings       = local.existing ? keys(local.zone_settings) : []
    dnssec         = local.existing && local.zs.dnssec == true
    bot_management = local.existing && local.zs.bot_fight_mode != null
    members = { for m in flatten(data.cloudflare_account_members.existing[*].result) : lower(m.email) => m.id
    if contains(keys(local.cf.members), lower(m.email)) }
  }
}
