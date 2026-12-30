# The SIEM add-on's settings (docs/siem.md).

locals {
  siem_on = local.features.security.siem == true
  siem_in = merge(local.d.siem, try(local.c.siem, {}))

  siem_collector_role = "aws-security-siem-collect-role"

  # Who holds Google super admin through this config, by team or by grant.
  siem_google_super_admins = sort(distinct([for x in local.google_admin_pairs : x.email if x.role == "super-admin"]))

  siem = local.siem_on ? {
    name       = "aws-security-siem" # every function, role and rule starts with it
    table      = "aws-security-siem-activity-ddb"
    prefix     = "siem/"           # the SIEM's own objects in the archive bucket
    parameters = "/jumpstart/siem" # SSM parameters the setup scripts write
    keep_days  = 365               # how long person search reaches back
    event      = local.monitoring_events.siem
    # The client's GitHub access app, in the management account, lets the collector in.
    collector_role = local.siem_collector_role
    github_access = {
      role      = "${local.github_access_name}-siem-role"
      functions = { for f in ["read_security", "set_webhook"] : f => "${local.github_access_name}-${replace(f, "_", "-")}-fn" }
    }
    # Who may search, and the role Jumpstart's app searches through.
    search = {
      role              = local.monitoring_hub_names.siem_search_role
      trusted_principal = "arn:aws:iam::${coalesce(local.monitoring_in.jumpstart_account_id, "-")}:role/${local.monitoring_hub_names.console_role}"
      external_id       = try(tostring(local.monitoring_in.external_id), null)
    }
    # What should be true according to jumpstart.yaml, so a change made through
    # a pull request never alerts.
    expected = {
      client        = local.client.name
      people        = { for p in local.people : p.email => { name = "${p.given_name} ${p.family_name}", github = p.github, status = p.status } }
      person_search = local.siem_in.person_search
      searchers     = sort(distinct([for e, p in local.active_people : e if length(setintersection(p.teams, local.siem_in.searchers)) > 0 && !p.jumpstart]))
      staff_search  = local.siem_in.jumpstart_staff_search
      aws = {
        trail    = local.features.logs.org_trail
        ci_roles = local.ci_role_name_pattern
      }
      github = {
        org          = try(tostring(local.github.org), null)
        owners       = local.github_owners
        trusted_apps = [for a in local.siem_in.trusted_github_apps : lower(tostring(a))]
      }
      google = {
        terraform_admin = try(tostring(local.identity.terraform_admin), null)
        super_admins    = local.siem_google_super_admins
      }
      cloudflare = {
        account_id   = try(tostring(local.cloudflare.account_id), null)
        super_admins = [for e in local.cloudflare.super_admins : lower(tostring(e))]
      }
    }
  } : null

  bad_siem = !local.siem_on ? [] : concat(
    local.monitoring_in.enabled && local.monitoring_in.event_bus_arn != null ? [] : ["features.security.siem needs monitoring on with an event_bus_arn, because its alerts and person search reach you through Jumpstart's app"],
    contains(keys(local.accounts), local.log_account) ? [] : ["features.security.siem runs in the ${local.log_account} account, so aws.accounts must keep it"],
    contains([true, false], local.siem_in.person_search) ? [] : ["siem.person_search must be true or false"],
    contains([true, false], local.siem_in.jumpstart_staff_search) ? [] : ["siem.jumpstart_staff_search must be true or false"],
    [for t in local.siem_in.searchers : "siem.searchers: unknown team ${t}" if !contains(keys(local.access), t)],
    [for k in keys(try(local.c.siem, {})) : "siem.${k} is not a setting; use ${join(", ", keys(local.d.siem))}" if !contains(keys(local.d.siem), k)],
    [for a in local.siem_in.trusted_github_apps : "siem.trusted_github_apps: ${a} is not an app slug, like renovate" if !can(regex("^[A-Za-z0-9-]+$", tostring(a)))],
  )
}
