output "client" {
  description = "Client identity: name, prefix, domain, regions."
  value       = local.client

  precondition {
    condition     = can(regex("^[a-z][a-z0-9]{1,9}$", local.prefix))
    error_message = "client.prefix must be 2-10 characters, lowercase letters and digits, starting with a letter."
  }
  precondition {
    condition     = can(regex("^([a-z0-9-]+\\.)+[a-z]{2,}$", local.client.domain))
    error_message = "client.domain must be a domain name such as example.com."
  }
  precondition {
    condition     = contains(local.client.regions.allowed, local.client.regions.primary)
    error_message = "client.regions.allowed must include client.regions.primary."
  }
  precondition {
    condition     = length(local.unknown_teams) == 0
    error_message = "These people are in teams that have no entry under access: ${join(", ", local.unknown_teams)}."
  }
  precondition {
    condition     = length(local.invalid_pairs) == 0
    error_message = "Unknown scope or role in access or grants: ${join(", ", local.invalid_pairs)}. Scopes are environment names, shared, security and mgmt; roles are the keys of aws.roles."
  }
  precondition {
    condition     = length(local.standing_protected_access) == 0
    error_message = "Protected environments only take readonly in the access matrix, and data for the teams in github.owners; use a grant with an expiry instead: ${join("; ", local.standing_protected_access)}."
  }
  precondition {
    condition     = length(local.standing_mgmt_access) == 0
    error_message = "With strict, a team's standing access to the management account is view or billing; use a grant for anything else: ${join("; ", local.standing_mgmt_access)}."
  }
  precondition {
    condition     = length(local.bad_root_signin_alert) == 0
    error_message = "Fix aws.root_signin_alert: ${join("; ", local.bad_root_signin_alert)}."
  }
  precondition {
    condition     = length(local.bad_grants) == 0
    error_message = "Fix these grants (docs/access-requests.md): ${join("; ", local.bad_grants)}."
  }
  precondition {
    condition     = length(local.bad_policy) == 0
    error_message = "Fix access_policy: ${join("; ", local.bad_policy)}."
  }
  precondition {
    condition     = length(local.bad_access_matrix) == 0
    error_message = "Fix the access matrix: ${join("; ", local.bad_access_matrix)}."
  }
  precondition {
    condition     = length(local.bad_github) == 0
    error_message = "Fix the github settings: ${join("; ", local.bad_github)}."
  }
  precondition {
    condition     = length(local.bad_runners) == 0
    error_message = "Fix ci.runners: ${join("; ", local.bad_runners)}."
  }
  precondition {
    condition     = length(local.cidr_overlaps) == 0
    error_message = "Network CIDRs overlap: ${join(", ", local.cidr_overlaps)}."
  }
  precondition {
    condition     = length(local.long_permission_sets) == 0
    error_message = "Permission set names (aws-<env>-<role>-ps, or <Env>-<display> with aws.friendly_sign_in) must be 32 characters or fewer; shorten the environment, the role or its display name: ${join(", ", local.long_permission_sets)}."
  }
  precondition {
    condition     = length(local.shared_names) == 0
    error_message = "With aws.friendly_sign_in, every AWS sign-in name must be different. Use only one of the roles, or change a role's display name under aws.roles: ${join("; ", [for n in local.shared_names : "${n} is ${join(" and ", [for k, v in local.friendly_names : k if lower(v) == lower(n)])}"])}."
  }
  precondition {
    condition     = contains([true, false], local.aws_settings.friendly_sign_in)
    error_message = "aws.friendly_sign_in must be true or false."
  }
  precondition {
    condition     = contains(["free", "team", "enterprise"], local.github.plan)
    error_message = "github.plan must be free, team or enterprise."
  }
  precondition {
    condition     = contains(["free", "pro", "business", "enterprise"], local.cloudflare.plan)
    error_message = "cloudflare.plan must be free, pro, business or enterprise."
  }
  precondition {
    condition     = length(local.unenforced_protected_envs) == 0
    error_message = "github.plan free can't enforce rules on private repos, so nothing would stop a push straight to main for protected environments (${join(", ", local.unenforced_protected_envs)}). Use plan: team, or set github.unenforced_main_ok: true while those environments run no workloads."
  }
  precondition {
    condition     = length(local.bad_services) == 0 && length(local.bad_databases) == 0
    error_message = "Fix these services and databases: ${join("; ", concat(local.bad_services, local.bad_databases))}."
  }
  precondition {
    condition     = length(local.bad_service_hosts) == 0
    error_message = "Fix these service addresses (docs/golden-paths.md): ${join("; ", local.bad_service_hosts)}."
  }
  precondition {
    condition     = length(local.bad_sign_in) == 0
    error_message = "Fix the cloudflare sign-in: ${join("; ", local.bad_sign_in)}."
  }
  precondition {
    condition     = length(local.bad_sites) == 0
    error_message = "Fix these sites: ${join("; ", local.bad_sites)}."
  }
  precondition {
    condition     = length(local.bad_tunnels) == 0
    error_message = "Fix these tunnels and tunnel services (docs/tunnels.md): ${join("; ", local.bad_tunnels)}."
  }
  precondition {
    condition     = length(local.bad_cf_apps) == 0
    error_message = "Fix these Cloudflare apps (docs/cloudflare-apps.md): ${join("; ", local.bad_cf_apps)}."
  }
  precondition {
    condition     = length(local.missing_databases) == 0
    error_message = "A service names a database that doesn't run in the same environment: ${join(", ", local.missing_databases)}."
  }
  precondition {
    condition     = length(local.bad_caches) == 0
    error_message = "Fix these caches: ${join("; ", local.bad_caches)}."
  }
  precondition {
    condition     = length(local.long_names) == 0
    error_message = "Load balancer and target group names must be 32 characters or fewer; shorten the environment or service name: ${join(", ", local.long_names)}."
  }
  precondition {
    condition     = length(local.bad_status) == 0
    error_message = "A person's status must be active or suspended: ${join(", ", local.bad_status)}."
  }
  precondition {
    condition     = length(local.duplicate_people) == 0
    error_message = "Each email may appear once under people: ${join(", ", local.duplicate_people)}."
  }
  precondition {
    condition     = try(local.identity.service_account, null) == null || can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]@[a-z][a-z0-9-]{4,28}[a-z0-9]\\.iam\\.gserviceaccount\\.com$", local.identity.service_account))
    error_message = "identity.service_account must be a service account email: <name>@<project>.iam.gserviceaccount.com."
  }
  precondition {
    condition     = contains(["google-workspace", "cloud-identity-free"], local.identity.provider)
    error_message = "identity.provider must be google-workspace or cloud-identity-free."
  }
  precondition {
    condition     = contains(["none", "vpc", "hub"], local.network.mode)
    error_message = "network.mode must be none, vpc or hub."
  }
  precondition {
    condition     = !local.network.inspection || local.network.mode == "hub"
    error_message = "network.inspection needs network.mode: hub, because the firewall sits in the hub's egress path."
  }
  precondition {
    condition     = contains(keys(local.d.scales), local.scale)
    error_message = "scale must be one of: ${join(", ", keys(local.d.scales))}."
  }
  precondition {
    condition     = length(local.unknown_features) == 0
    error_message = "Unknown feature switches (see features in modules/config/defaults.yaml): ${join(", ", local.unknown_features)}."
  }
  precondition {
    condition     = length(local.bad_features) == 0
    error_message = "Fix these feature switches: ${join("; ", local.bad_features)}."
  }
  precondition {
    condition     = length(local.bad_scale) == 0 && length(local.bad_deployments) == 0
    error_message = "Fix these services: ${join("; ", concat(local.bad_scale, local.bad_deployments))}. The scale's floor (features.service.min_tasks) applies in protected envs."
  }
  precondition {
    condition     = length(local.bad_releases) == 0
    error_message = "Fix the release settings (docs/releases.md): ${join("; ", local.bad_releases)}."
  }
  precondition {
    condition     = length(local.bad_sandbox) == 0
    error_message = "Fix the sandbox accounts (docs/sandbox.md): ${join("; ", local.bad_sandbox)}."
  }
}

output "existing_setup" {
  description = "Whether the client had a setup before Jumpstart, whose settings are kept (docs/existing-setup.md)."
  value       = local.existing_setup

  precondition {
    condition     = contains([true, false], local.existing_in)
    error_message = "existing_setup must be true or false."
  }
  precondition {
    condition     = contains([true, false], try(local.c.strict, local.d.strict))
    error_message = "strict must be true or false."
  }
}

output "jumpstart" {
  description = "How much Jumpstart may reach (docs/monitoring.md): mode, whether its engineers may hold grants, who approves them, and the engineers listed in people."
  value = {
    mode               = local.jumpstart.mode
    engineer_access    = local.jumpstart.engineer_access
    engineer_approvers = local.jumpstart.engineer_approvers
    read_github        = local.jumpstart_reads_github
    open_pull_requests = local.jumpstart.open_pull_requests
    engineers          = local.jumpstart_engineers
    active_engineers   = sort([for e, p in local.active_people : e if p.jumpstart])
  }

  precondition {
    condition     = length(local.bad_jumpstart) == 0
    error_message = "Fix the jumpstart settings (docs/monitoring.md): ${join("; ", local.bad_jumpstart)}."
  }
}

output "monitoring" {
  description = "Jumpstart's read access into this client's accounts (docs/monitoring.md), or null when monitoring is off."
  value       = local.monitoring

  precondition {
    condition     = length(local.bad_monitoring) == 0
    error_message = "Fix the monitoring settings (docs/monitoring.md): ${join("; ", local.bad_monitoring)}."
  }
  precondition {
    condition     = length(local.bad_jumpstart) == 0
    error_message = "Fix the jumpstart settings (docs/monitoring.md): ${join("; ", local.bad_jumpstart)}."
  }
}

output "monitoring_hub" {
  description = "Jumpstart's own monitoring hub: sink, bus, paging topic and reader role, and the clients it watches; null unless monitoring_hub.enabled."
  value       = local.monitoring_hub

  precondition {
    condition     = length(local.bad_monitoring) == 0
    error_message = "Fix the monitoring settings (docs/monitoring.md): ${join("; ", local.bad_monitoring)}."
  }
}

output "releases" {
  description = "Which environments deploy from main and which from release tags, where release images come from, and the release tag patterns. Read by the deploy and release workflows' docs and the resources doc."
  value = {
    deploys_from = local.deploys_from
    main_envs    = local.main_envs
    release_envs = local.release_envs
    source_env   = local.release_source
    tag_patterns = local.github.tag_ruleset.patterns
    keep_images  = local.releases_in.keep_images
    app_id       = local.release_app_id
    # The GitHub environment each release environment's infra applies from.
    infra_environments = local.ci.release_environments
  }
}

output "scale" {
  description = "free, startup, growth or enterprise, and every feature switch after the client's overrides."
  value = {
    name     = local.scale
    features = local.features
  }
}

output "security" {
  description = "Org-wide security services run from the security-audit account as delegated administrator (aws-security-services): GuardDuty's regions, protection plans and finding frequency, or null when off."
  value       = local.security
}

output "tags" {
  description = "Default tags for every provider that supports them."
  value       = local.tags
}

output "identity" {
  value = local.identity
}

output "people" {
  description = "Every person, keyed by email, including suspended ones."
  value       = { for p in local.people : p.email => p }
}

output "environments" {
  value = local.environments

  precondition {
    condition     = length(local.bad_adopted) == 0
    error_message = "Fix the environments that run in accounts you already had (docs/existing-setup.md): ${join("; ", local.bad_adopted)}."
  }
}

output "network" {
  value = local.network
}

output "networks" {
  description = "Each environment's network, for env-vpc: its name, addresses, zones and flow logs. Empty with network.mode: none."
  value       = local.networks
}

output "github" {
  description = "Org settings, rulesets, and the teams, members (login -> admin|member) and repos (with team and user permissions) Terraform manages."
  value       = local.github_out
}

output "cloudflare" {
  description = "Zone settings, Cloudflare roles with their Access groups, dashboard members (email -> account roles), Access apps and the portal."
  value       = local.cloudflare_out
}

output "access" {
  description = "The access policy, what can be granted with its rule, and every grant with its rule and who may approve it. Read by the approval check and the access portal."
  value = {
    policy  = local.access_policy
    catalog = local.access_catalog
    grants  = local.access_grants
    # GitHub login -> email.
    logins = { for e, p in local.active_people : lower(p.github) => e if p.github != null }
  }
}

output "google" {
  description = "Workspace users (suspended ones included), the custom schema, and every group with its flattened members."
  value       = local.google
}

output "apps" {
  description = "Golden-path workloads: the ECS platform per environment, services, databases, caches and Cloudflare apps keyed <env>/<name>, and static sites, tunnels and tunnel services by name, every name derived."
  value = {
    platforms = local.ecs_platforms
    services  = local.services
    databases = local.databases
    caches    = local.caches
    # Web apps on Cloudflare Workers.
    cloudflare_apps = local.cf_apps
    # Static sites on Cloudflare Pages, by name.
    sites = local.sites_out
    # Tunnels, the apps they publish, and who their health alerts email.
    tunnels             = local.tunnels
    tunnel_services     = local.tunnel_services
    tunnel_alert_emails = local.tunnel_alert_emails
  }
}

output "backup" {
  description = "AWS Backup per environment (envs with a plan only), and the air-gapped vault in the backup account, or null."
  value = {
    envs          = local.backups
    central_vault = local.central_vault
  }
}

output "logs" {
  description = "The org log archive: which account holds it, retention and lock, and what feeds it; with the SIEM that reads it, or null (docs/siem.md)."
  value       = local.logs

  precondition {
    condition     = length(local.bad_siem) == 0
    error_message = "Fix the SIEM settings (docs/siem.md): ${join("; ", local.bad_siem)}."
  }
}

output "runners" {
  description = "Where each class of CI job runs: the labels for JUMPSTART_RUNNERS, the CodeBuild runners the ci-runners stack builds, the on-prem bridge's settings, and the commands that set up each Docker machine."
  value       = local.runners
}

output "ci" {
  description = "CI role names, the GitHub OIDC subjects each one trusts, and the nightly drift check's settings (docs/drift.md)."
  value       = local.ci

  precondition {
    condition     = length(local.bad_drift) == 0
    error_message = "Fix the drift settings (docs/drift.md): ${join("; ", local.bad_drift)}."
  }
}

output "aws" {
  description = "Everything the AWS stacks build, already named."
  value = {
    existing        = local.existing_setup
    primary_region  = local.client.regions.primary
    state_region    = coalesce(try(local.client.regions.state, null), local.client.regions.primary)
    allowed_regions = local.client.regions.allowed
    protected_envs  = local.protected_envs
    scope_display   = local.scope_display
    accounts        = local.accounts
    top_ous         = local.top_ous
    child_ous       = local.child_ous
    adopted_ou      = local.adopted_ou
    permission_sets = merge(local.permission_sets, local.sandbox_permission_sets)
    groups          = local.groups
    assignments     = local.assignments
    users           = local.aws_users
    # Cloud resources are named <saas>-<env>-<name>-<type>.
    boundary_policy   = "aws-org-workload-boundary-policy"
    boundary_stackset = "aws-org-workload-boundary-stackset"
    ci_role_pattern   = local.ci_role_name_pattern
    # Jumpstart's monitoring roles, which only CI and StackSets may change.
    jumpstart_role_pattern = "aws-*-jumpstart-*-role"
    monitoring             = local.monitoring
    state_bucket_format    = "aws-mgmt-tfstate-%s-s3"
    # Log buckets, for example cloudtrail: aws-security-<name>-logs-<account
    # id>-s3.
    log_bucket_format  = "aws-security-%s-logs-%s-s3"
    log_bucket_pattern = "aws-security-*-logs-*-s3"
    scp_names = merge(
      { baseline = "aws-org-baseline-scp" },
      { for e in local.protected_envs : "protected-${e}" => "aws-${e}-protected-scp" },
    )
    active_grants     = local.active_aws_grants
    security_services = local.features.security
    # Denies everything to accounts in the Suspended OU.
    suspended_scp = contains(local.ou_paths, "Suspended") ? "aws-org-suspended-scp" : null
    # Data perimeter: S3, KMS, STS, SQS and Secrets Manager only answer the
    # organization and AWS services. Tag a resource
    # jumpstart:external-access=true to exempt it.
    data_perimeter_rcp = local.features.security.data_perimeter ? "aws-org-data-perimeter-rcp" : null
    # Lets AWS Backup copy between accounts.
    cross_account_backup = local.features.backup.copy_to_backup_account
    # An account per person with its own budget (docs/sandbox.md).
    sandbox = {
      ou             = "Sandbox"
      accounts       = local.sandbox_accounts
      permission_set = one(keys(local.sandbox_permission_sets))
      alert_percents = local.sandbox_in.alert_percents
      admin_email    = try(local.accounts.mgmt.email, "")
      scp            = "aws-sandbox-isolation-scp"
      # The nightly cleanup, or null.
      cleanup = local.sandbox_cleanup
    }
    # The alert for a root sign-in to the management account, or null.
    root_signin = local.root_signin
    # A monthly budget over every account, or null.
    budget = local.features.billing.budget_usd == null ? null : {
      name      = "aws-org-cost-budget"
      limit_usd = local.features.billing.budget_usd
      emails    = [try(local.accounts.mgmt.email, "")]
    }
  }
}
