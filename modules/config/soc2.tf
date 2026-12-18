# SOC 2 (docs/soc2.md): the floor a Type 2 auditor expects from the settings
# in jumpstart.yaml, as a list of checks with the Trust Services Criteria
# each one backs. readiness reports them; enforced fails the plan on any
# that fall short. Payment for the add-on is checked where the client turns
# enforcement on (the client app opens that PR), not here.

locals {
  compliance = merge(local.d.compliance, try(local.c.compliance, {}))
  soc2_mode  = try(tostring(local.compliance.soc2), "")

  # The evidence locker: on once enforced, or earlier when the client asks,
  # so the record starts before the observation window. It lives in the log
  # account, named like the log archive (aws-security-evidence-logs-<account
  # id>-s3), so the baseline SCP protects it the same way. Only the nightly
  # job on main can write to it, through a role that can do nothing else.
  evidence_setting = try(local.compliance.evidence_locker, null)
  evidence_on      = local.soc2_mode == "enforced" || (local.soc2_mode == "readiness" && local.evidence_setting == true)
  evidence_days    = try(tonumber(local.compliance.evidence_days), -1)
  evidence = local.evidence_on ? {
    account          = local.log_account
    account_variable = "AWS_EVIDENCE_ACCOUNT_ID" # on the ci repo; gh-org fills in the ID
    name             = "evidence"
    bucket_format    = "aws-security-evidence-logs-%s-s3"
    prefix           = "snapshots/"
    region           = local.client.regions.primary
    role             = "aws-security-evidence-role"
    reader_role      = "aws-security-evidence-reader-role" # the auditor export's
    retention_days   = local.evidence_days
    lock_mode        = local.features.logs.lock_mode
    # The nightly workflow: scheduled runs are on main, and on GitHub Team
    # its jobs may run in the infra environment.
    subjects = distinct(concat(local.ci_main_subjects, local.ci_repo == null ? [] : ["${local.ci_sub}:ref:refs/heads/main"]))
  } : null

  # The quarterly access review (reusable-workflows' access-review): who
  # signs it off, and the folder under infra/ its files go in.
  access_reviewers = try(tolist(local.compliance.access_reviewers), [])
  access_review = {
    reviewers = local.access_reviewers
    folder    = "access-reviews"
  }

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
      id       = "evidence_locker"
      title    = "A dated record each night of access, changes and these grades, that nobody can alter"
      criteria = ["CC4.1"]
      pass     = local.evidence_on
      fix      = "Set compliance.evidence_locker: true (enforced turns it on), apply the logs and github stacks, and keep the evidence job in the nightly workflow."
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

  # What an auditor also asks for that no setting can show: these need a
  # person, and the client app lists them as "yours to do". ask is what the
  # auditor will want to see.
  soc2_people = [
    {
      id       = "policies"
      title    = "Written security policies, approved by leadership and read by staff"
      criteria = ["CC1.1", "CC2.2", "CC5.3"]
      ask      = "The policy set, when it was approved, and each person's acknowledgement."
    },
    {
      id       = "people"
      title    = "Background checks, security training and an org chart"
      criteria = ["CC1.3", "CC1.4", "CC2.2"]
      ask      = "Training records and background checks for everyone who joined during the window."
    },
    {
      id       = "risk_assessment"
      title    = "A risk assessment, reviewed at least once a year"
      criteria = ["CC3.1", "CC3.2", "CC3.3", "CC3.4"]
      ask      = "The risk register and the date of its last review."
    },
    {
      id       = "access_reviews"
      title    = "Access reviewed every quarter, and leavers removed promptly"
      criteria = ["CC6.2", "CC6.3"]
      ask      = "Each quarter's review and its sign-off (the access review PR Jumpstart opens), and when each leaver lost access."
    },
    {
      id       = "endpoints"
      title    = "Company laptops encrypted, screen-locked and kept up to date"
      criteria = ["CC6.8"]
      ask      = "A device management report, or a screenshot per laptop."
    },
    {
      id       = "incident_response"
      title    = "An incident response plan, tested once a year"
      criteria = ["CC7.4", "CC7.5"]
      ask      = "The plan, and notes from the last exercise or real incident."
    },
    {
      id       = "continuity"
      title    = "A business continuity and disaster recovery plan"
      criteria = ["CC9.1"]
      ask      = "The plan and when it was last tested."
    },
    {
      id       = "vendors"
      title    = "A vendor list, with each critical vendor's own SOC 2 report reviewed"
      criteria = ["CC9.2"]
      ask      = "The list, and the reports you reviewed with the date of each review."
    },
  ]

  soc2 = {
    mode = local.soc2_mode
    # Enforcing needs the startup scale or above; readiness works at any.
    can_enforce = local.scale != "free"
    checks      = local.soc2_mode == "off" ? [] : local.soc2_checks
    gaps        = local.soc2_mode == "off" ? [] : local.soc2_gaps
    people      = local.soc2_mode == "off" ? [] : local.soc2_people
    ready       = local.scale != "free" && length(local.soc2_gaps) == 0
    # Where the nightly job writes its snapshot, or null when the locker is off.
    evidence = local.evidence
    # The quarterly access review's sign-off teams and folder.
    access_review = local.soc2_mode == "off" ? null : local.access_review
  }

  bad_compliance = concat(
    contains(["off", "readiness", "enforced"], local.soc2_mode) ? [] : ["compliance.soc2 must be off, readiness or enforced"],
    local.soc2_mode != "enforced" || local.scale != "free" ? [] : ["compliance.soc2: enforced needs the startup scale or above (readiness works at any scale)"],
    local.evidence_setting == null || try(contains(["true", "false"], tostring(local.evidence_setting)), false) ? [] : ["compliance.evidence_locker must be true, false or null"],
    local.soc2_mode != "enforced" || local.evidence_setting != false ? [] : ["compliance.evidence_locker can't be false while compliance.soc2 is enforced"],
    local.soc2_mode != "off" || local.evidence_setting != true ? [] : ["compliance.evidence_locker needs compliance.soc2: readiness or enforced"],
    local.evidence_days >= 365 && floor(local.evidence_days) == local.evidence_days ? [] : ["compliance.evidence_days must be a whole number of days, 365 or more, so the record covers a 12-month window"],
    !local.evidence_on || contains(keys(local.accounts), local.log_account) ? [] : ["the evidence locker lives in the log account, so aws.accounts needs ${local.log_account}"],
    !local.evidence_on || local.ci_repo != null ? [] : ["the evidence locker is written by the nightly workflow, so it needs ci.repo"],
    length(local.access_reviewers) > 0 ? [] : ["compliance.access_reviewers needs at least one team to sign off access reviews"],
    [for t in local.access_reviewers : "compliance.access_reviewers: unknown team ${t}" if !contains(keys(local.access), t)],
  )
  soc2_enforced_gaps = local.soc2_mode == "enforced" && !var.grade_only ? [for c in local.soc2_checks : "${c.id}: ${c.fix}" if !c.pass] : []
}

output "compliance" {
  description = "SOC 2 (docs/soc2.md): the mode, each floor setting with the Trust Services Criteria it backs and whether this config meets it, and the controls that need a person. Read by the nightly report and the client app."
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
