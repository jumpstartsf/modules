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

  # Availability and Confidentiality: opt-in categories for a report that
  # covers them. Each adds its checks and its people controls; Security, the
  # one every report includes, is always on. Processing Integrity and Privacy
  # are about the client's application, which no setting here covers.
  availability_setting    = try(local.compliance.availability, false)
  confidentiality_setting = try(local.compliance.confidentiality, false)
  availability_on         = local.availability_setting == true
  confidentiality_on      = local.confidentiality_setting == true
  soc2_categories = concat(["security"],
    local.availability_on ? ["availability"] : [],
  local.confidentiality_on ? ["confidentiality"] : [])

  soc2_services    = { for k, s in local.services : k => s if s.protected }
  soc2_databases   = { for k, d in local.databases : k => d if d.protected }
  soc2_one_task    = sort([for k, s in local.soc2_services : k if s.scale.min < 2])
  soc2_one_az      = sort([for k, d in local.soc2_databases : k if !d.multi_az])
  soc2_logs_kept   = sort([for k, s in local.soc2_services : k if s.log_retention == 0])
  soc2_forwarded   = keys(try(local.monitoring.forward, {}))
  soc2_backup_copy = local.features.backup.copy_to_backup_account || local.features.backup.copy_region != null

  # The client's application, as far as Jumpstart hosts it: the services,
  # databases and sites in this file, and the repos they deploy from. Their
  # golden paths build most controls in; these checks show them per workload,
  # and only when there is a workload to show. A database or host outside
  # this file isn't covered: it belongs on the vendor list.
  soc2_app_repos     = sort(distinct(compact(concat(values(local.service_repo), [for s in local.sites : s.repo]))))
  soc2_app_unscanned = [for r in local.soc2_app_repos : r if !contains(try(local.github_repos[r].required_checks, []), "secrets / scan")]
  soc2_app_db_names  = sort(distinct([for d in local.databases : d.name]))
  soc2_app_svc_names = sort(distinct([for s in local.services : s.name]))

  soc2_private_repos = sort([for n, r in local.github.repos : n if try(r.visibility, "private") != "public"])
  soc2_zone          = local.cloudflare.zone_security

  # Settings Jumpstart can't turn off at all (SSO only, no IAM users or keys
  # in protected envs, time-boxed grants, encrypted private databases) are
  # left out: there is nothing in this file to get wrong.
  soc2_security_checks = [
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

  # The application's hosting. Built in means the golden path always does
  # it: shown so the client and auditor see it, never a gap.
  soc2_app_checks = concat(
    length(local.databases) == 0 ? [] : [
      {
        id       = "app_db_encryption"
        title    = "App databases are encrypted at rest, with their own KMS key in protected environments, and accept only TLS connections"
        criteria = ["CC6.1", "CC6.7"]
        pass     = true
        built_in = true
        fix      = "Built in to Jumpstart's databases (${join(", ", local.soc2_app_db_names)}): nothing to change."
      },
      {
        id       = "app_db_private"
        title    = "App databases have no public endpoint, accept only their own services, and use a password AWS manages and rotates"
        criteria = ["CC6.1", "CC6.6"]
        pass     = true
        built_in = true
        fix      = "Built in to Jumpstart's databases (${join(", ", local.soc2_app_db_names)}): nothing to change."
      },
    ],
    length(local.services) == 0 ? [] : [
      {
        id       = "app_service_boundary"
        title    = "App services take traffic only from their load balancer, which serves TLS 1.2 or above"
        criteria = ["CC6.6", "CC6.7"]
        pass     = true
        built_in = true
        fix      = "Built in to Jumpstart's services (${join(", ", local.soc2_app_svc_names)}): nothing to change."
      },
      {
        id       = "app_image_scan"
        title    = "Each service's image is built, tested and scanned before its pull request can merge, failing by default on fixable High and Critical vulnerabilities"
        criteria = ["CC7.1", "CC8.1"]
        pass     = true
        built_in = true
        fix      = "Built in: each service's \"<service> ready\" check is required on its repo. Keep scan_fail_on at HIGH or stricter in its deploy workflow."
      },
    ],
    length(local.soc2_app_repos) == 0 ? [] : [
      {
        id       = "app_secret_scan"
        title    = "Every repo an app service or site deploys from scans its pull requests for secrets"
        criteria = ["CC6.1", "CC7.1"]
        pass     = length(local.soc2_app_unscanned) == 0
        built_in = false
        fix      = "Add \"secrets / scan\" to github.repos.<repo>.required_checks for ${join(", ", local.soc2_app_unscanned)}, and copy the starter's .github/workflows/secrets.yml into each."
      },
    ],
  )

  # Availability (A1): capacity watched, no single task or database between
  # the client and an outage, backups kept apart and proven by restoring.
  # Each passes when there is nothing in a protected environment to check.
  soc2_availability_checks = [
    {
      id       = "capacity_alarms"
      title    = "Alarms on service errors and unhealthy tasks, and AWS Health events, reach someone who responds"
      criteria = ["A1.1", "A1.2"]
      pass     = local.features.service.alarms && local.monitoring != null && contains(local.soc2_forwarded, "alarms") && contains(local.soc2_forwarded, "health")
      fix      = "Keep features.service.alarms: true, and turn on monitoring with alarms and health in monitoring.forward."
    },
    {
      id       = "service_redundancy"
      title    = "Every service in a protected environment runs at least 2 tasks, which ECS spreads across zones"
      criteria = ["A1.2"]
      pass     = length(local.soc2_one_task) == 0
      fix      = "Set features.service.min_tasks: 2, or scale.min: 2 on ${join(", ", local.soc2_one_task)}."
    },
    {
      id       = "db_standby"
      title    = "Every protected database has a standby in a second availability zone"
      criteria = ["A1.2"]
      pass     = length(local.soc2_one_az) == 0
      fix      = "Set features.database.multi_az: true, which doubles the instance price (single-zone now: ${join(", ", local.soc2_one_az)})."
    },
    {
      id       = "backup_copies"
      title    = "Protected databases are backed up daily by AWS Backup, with a copy in another account or region"
      criteria = ["A1.2"]
      pass     = length(local.soc2_databases) == 0 || (local.features.backup.plan && local.soc2_backup_copy)
      fix      = "Set features.backup.plan: true and backup.copy_region to a second region in client.regions.allowed (or org.backup_account and backup.copy_to_backup_account: true)."
    },
    {
      id       = "restore_tests"
      title    = "Each protected database is restored from its backup every month, to prove recovery works"
      criteria = ["A1.3"]
      pass     = length(local.soc2_databases) == 0 || (local.features.backup.plan && local.features.backup.restore_testing)
      fix      = "Set features.backup.plan: true and features.backup.restore_testing: true."
    },
  ]

  # Confidentiality (C1): encryption, private databases and SSO-only access
  # are always on, so C1.1 has nothing to get wrong here. What's left is
  # disposal: nothing in a protected environment kept forever.
  soc2_confidentiality_checks = [
    {
      id       = "retention_bounded"
      title    = "Every log and backup in a protected environment expires, so confidential data doesn't outlive its retention"
      criteria = ["C1.2"]
      pass     = length(local.soc2_logs_kept) == 0
      fix      = "Give ${join(", ", local.soc2_logs_kept)} a log_retention_days above 0 (0 keeps its logs forever)."
    },
  ]

  # scope: infrastructure (the foundation) or application (its hosting).
  soc2_checks = concat(
    [for c in local.soc2_security_checks : merge(c, { category = "security", scope = "infrastructure", built_in = false })],
    [for c in local.soc2_app_checks : merge(c, { category = "security", scope = "application" })],
    local.availability_on ? [for c in local.soc2_availability_checks : merge(c, { category = "availability", scope = "infrastructure", built_in = false })] : [],
    local.confidentiality_on ? [for c in local.soc2_confidentiality_checks : merge(c, { category = "confidentiality", scope = "infrastructure", built_in = false })] : [],
  )

  soc2_gaps = [for c in local.soc2_checks : c.id if !c.pass]

  # What an auditor also asks for that no setting can show: these need a
  # person, and the client app lists them as "yours to do". ask is what the
  # auditor will want to see.
  soc2_security_people = [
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
      criteria = concat(["CC9.1"], local.availability_on ? ["A1.2", "A1.3"] : [])
      ask      = "The plan and when it was last tested."
    },
    {
      id       = "vendors"
      title    = "A vendor list, with each critical vendor's own SOC 2 report reviewed"
      criteria = ["CC9.2"]
      ask      = "The list, and the reports you reviewed with the date of each review."
    },
  ]

  # The application's own code: no hosting setting shows these.
  soc2_app_people = [
    {
      id       = "app_sign_in"
      title    = "How people sign in to your application: MFA for your staff's admin access, and your customers' password or SSO rules"
      criteria = ["CC6.1"]
      ask      = "Your sign-in settings, and proof that admin access needs MFA."
    },
    {
      id       = "app_access_control"
      title    = "Role checks and tenant separation in your application, so each customer sees only their own data"
      criteria = ["CC6.1", "CC6.3"]
      ask      = "How access is checked in the code, and the tests that cover it."
    },
    {
      id       = "app_audit_log"
      title    = "A log of who did what in your application, kept like the rest of your logs"
      criteria = ["CC7.2"]
      ask      = "Sample entries, and how long they are kept."
    },
    {
      id       = "pentest"
      title    = "A penetration test of your application once a year, with its findings fixed"
      criteria = ["CC4.1", "CC7.1"]
      ask      = "The last report, and what was fixed."
    },
  ]

  soc2_availability_people = [
    {
      id       = "availability_commitments"
      title    = "Availability commitments to customers, and capacity reviewed against them"
      criteria = ["A1.1"]
      ask      = "Your uptime commitment, recovery time and point objectives, and the last capacity review."
    },
  ]

  soc2_confidentiality_people = [
    {
      id       = "data_inventory"
      title    = "Confidential data classified, with a list of the systems that hold it"
      criteria = ["C1.1"]
      ask      = "The classification policy and the inventory."
    },
    {
      id       = "confidentiality_agreements"
      title    = "Staff and vendors bound by confidentiality agreements"
      criteria = ["C1.1"]
      ask      = "Signed agreements for everyone who joined during the window, and the confidentiality terms of each vendor that holds confidential data."
    },
    {
      id       = "disposal"
      title    = "Confidential data deleted when its retention ends, including when a customer leaves"
      criteria = ["C1.2"]
      ask      = "The retention schedule, and records of the deletions made during the window."
    },
  ]

  soc2_people = concat(
    [for p in local.soc2_security_people : merge(p, { category = "security", scope = "organization" })],
    [for p in local.soc2_app_people : merge(p, { category = "security", scope = "application" })],
    local.availability_on ? [for p in local.soc2_availability_people : merge(p, { category = "availability", scope = "organization" })] : [],
    local.confidentiality_on ? [for p in local.soc2_confidentiality_people : merge(p, { category = "confidentiality", scope = "organization" })] : [],
  )

  soc2 = {
    mode = local.soc2_mode
    # The categories graded: security, and availability and confidentiality
    # when the client turns them on.
    categories = local.soc2_mode == "off" ? [] : local.soc2_categories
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
    try(contains(["true", "false"], tostring(local.availability_setting)), false) ? [] : ["compliance.availability must be true or false"],
    try(contains(["true", "false"], tostring(local.confidentiality_setting)), false) ? [] : ["compliance.confidentiality must be true or false"],
    local.soc2_mode != "off" || !(local.availability_on || local.confidentiality_on) ? [] : ["compliance.availability and confidentiality need compliance.soc2: readiness or enforced"],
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
