# SOC 2 (docs/soc2.md): the floor a Type 2 auditor expects from the settings
# in jumpstart.yaml, as a list of checks with the Trust Services Criteria
# each one backs. readiness reports them; enforced fails the plan on any
# that fall short. Payment for the add-on is checked where the client turns
# enforcement on (the client app opens that PR), not here.

locals {
  compliance = merge(local.d.compliance, try(local.c.compliance, {}))
  soc2_mode  = try(tostring(local.compliance.soc2), "")

  soc2_private_repos = sort([for n, r in local.github.repos : n if try(r.visibility, "private") != "public"])
  soc2_zone          = local.cloudflare.zone_security

  # Settings Jumpstart can't turn off at all (SSO only, no IAM users or keys
  # in protected envs, time-boxed grants, encrypted private databases) are
  # left out: there is nothing in this file to get wrong.
  soc2_checks = [
    {
      id       = "org_trail"
      title    = "One org CloudTrail, with file validation, into the locked log archive"
      criteria = ["CC4.1", "CC7.2"]
      pass     = local.features.logs.org_trail
      fix      = "Set features.logs.org_trail: true (the free scale turns it off)."
    },
    {
      id       = "log_retention"
      title    = "Org logs kept at least 365 days, so they cover a 12-month observation window"
      criteria = ["CC7.2"]
      pass     = local.features.logs.retention_days >= 365
      fix      = "Set features.logs.retention_days to 365 or more."
    },
    {
      id       = "guardduty"
      title    = "GuardDuty in every account and allowed region"
      criteria = ["CC7.2", "CC7.3"]
      pass     = local.security.guardduty != null && local.security.admin_account != null
      fix      = "Set features.security.guardduty: true (the free scale turns it off) and keep the security-audit account."
    },
    {
      id       = "findings_routed"
      title    = "GuardDuty findings reach someone who responds"
      criteria = ["CC7.3", "CC7.4"]
      pass     = local.monitoring != null && contains(keys(try(local.monitoring.forward, {})), "guardduty")
      fix      = "Turn on monitoring with guardduty in monitoring.forward, so Jumpstart pages on high findings."
    },
    {
      id       = "github_2fa"
      title    = "GitHub requires two-factor authentication"
      criteria = ["CC6.1"]
      pass     = local.github.org_settings.two_factor_required
      fix      = "Set github.org_settings.two_factor_required: true. Once enforced, the github stack also fails until the org's own setting is on."
    },
    {
      id       = "reviews"
      title    = "Default branches need an approving review, and a new push dismisses it"
      criteria = ["CC8.1"]
      pass     = local.github.default_branch_ruleset.required_approvals >= 1 && local.github.default_branch_ruleset.dismiss_stale_reviews
      fix      = "Set github.default_branch_ruleset.required_approvals to 1 or more and dismiss_stale_reviews: true."
    },
    {
      id       = "rules_enforced"
      title    = "Branch rules are enforced on every managed repo"
      criteria = ["CC8.1"]
      pass     = local.github.plan != "free" || length(local.soc2_private_repos) == 0
      fix      = "GitHub Free doesn't enforce rulesets on private repos (${join(", ", local.soc2_private_repos)}). Move to github.plan: team."
    },
    {
      id       = "secret_scan"
      title    = "Every pull request is scanned for secrets"
      criteria = ["CC6.1", "CC7.1"]
      pass     = contains(local.ci_settings.required_checks, "secrets / scan")
      fix      = "Keep \"secrets / scan\" in ci.required_checks."
    },
    {
      id       = "dependabot"
      title    = "Dependabot alerts and security updates on"
      criteria = ["CC7.1"]
      pass     = local.github.org_settings.dependabot_alerts && local.github.org_settings.dependabot_security_updates
      fix      = "Set github.org_settings.dependabot_alerts and dependabot_security_updates to true."
    },
    {
      id       = "tls"
      title    = "Cloudflare: Full (strict) TLS, 1.2 or above, Always Use HTTPS"
      criteria = ["CC6.7"]
      pass     = local.soc2_zone.ssl == "strict" && local.soc2_zone.always_use_https && contains(["1.2", "1.3"], tostring(local.soc2_zone.min_tls_version))
      fix      = "Set cloudflare.zone_security ssl: strict, min_tls_version: \"1.2\" and always_use_https: true."
    },
    {
      id       = "db_backups"
      title    = "Protected databases keep at least 7 days of point-in-time backups"
      criteria = ["CC7.5"]
      pass     = local.features.database.backup_days >= 7
      fix      = "Set features.database.backup_days to 7 or more."
    },
  ]

  soc2_gaps = [for c in local.soc2_checks : c.id if !c.pass]

  soc2 = {
    mode = local.soc2_mode
    # Enforcing needs the startup scale or above; readiness works at any.
    can_enforce = local.scale != "free"
    checks      = local.soc2_mode == "off" ? [] : local.soc2_checks
    gaps        = local.soc2_mode == "off" ? [] : local.soc2_gaps
    ready       = local.scale != "free" && length(local.soc2_gaps) == 0
  }

  bad_compliance = concat(
    contains(["off", "readiness", "enforced"], local.soc2_mode) ? [] : ["compliance.soc2 must be off, readiness or enforced"],
    local.soc2_mode != "enforced" || local.scale != "free" ? [] : ["compliance.soc2: enforced needs the startup scale or above (readiness works at any scale)"],
  )
  soc2_enforced_gaps = local.soc2_mode == "enforced" ? [for c in local.soc2_checks : "${c.id}: ${c.fix}" if !c.pass] : []
}

output "compliance" {
  description = "SOC 2 (docs/soc2.md): the mode, and each floor setting with the Trust Services Criteria it backs and whether this config meets it. Read by the scorecard and the client app."
  value       = { soc2 = local.soc2 }

  precondition {
    condition     = length(local.bad_compliance) == 0
    error_message = "Fix the compliance settings (docs/soc2.md): ${join("; ", local.bad_compliance)}."
  }
  precondition {
    condition     = length(local.soc2_enforced_gaps) == 0
    error_message = "SOC 2 is enforced, so these settings must hold (docs/soc2.md): ${join(" ", local.soc2_enforced_gaps)} Or set compliance.soc2: readiness to report them without failing."
  }
}
