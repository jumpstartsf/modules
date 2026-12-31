# Reads jumpstart.yaml, fills in the defaults, and works out every name, group,
# permission set and assignment the other modules use. Creates no resources.

locals {
  d = yamldecode(file(coalesce(var.defaults_file, "${path.module}/defaults.yaml")))
  c = yamldecode(file(var.config_file))

  # Keeps what the client already has (docs/existing-setup.md).
  existing_in    = try(local.c.existing_setup, local.d.existing_setup)
  existing_setup = local.existing_in == true
  existing       = { for k, v in local.d.existing : k => v if local.existing_setup }

  # The tighter access rules (docs/access-requests.md, "Strict access").
  strict = try(local.c.strict, local.d.strict) == true
  tight  = { for k, v in local.d.strict_settings : k => v if local.strict }

  # ---- merge ---------------------------------------------------------------

  client = merge(local.d.client, local.c.client, {
    regions = merge(local.d.client.regions, try(local.c.client.regions, {}))
  })
  prefix = local.client.prefix

  identity = merge(try(local.d.identity, {}), try(local.c.identity, {}), {
    # Set a role to null to remove it.
    admin_roles = { for k, v in merge(local.d.identity.admin_roles, try(local.c.identity.admin_roles, {})) : k => v if v != null }
  })
  access = merge(
    { for team, a in local.d.access : team => merge(a, try(local.tight.access[team], {})) },
    try(local.c.access, {}),
  )
  environments = try(local.c.environments, local.d.environments)
  network      = merge(local.d.network, try(local.preset.network, {}), try(local.c.network, {}))
  tags         = merge(local.d.tags, try(local.c.tags, {}), { org = local.prefix })

  # ---- scale and features ----------------------------------------------------
  # The defaults, then the scale's preset, then what an existing setup leaves
  # off, then the client's own switches.

  scale  = try(local.c.scale, local.d.scale)
  preset = try(local.d.scales[local.scale], {})
  features = { for group, defaults in local.d.features : group => {
    for k, v in merge(defaults, try(local.preset[group], {}), try(local.existing.features[group], {}), try(local.c.features[group], {})) : k => v
    if contains(keys(defaults), k)
  } }

  # Workload switches apply in protected environments; the others run the
  # startup values.
  env_features = { for e in keys(local.environments) : e => {
    database = try(local.environments[e].protected, false) ? local.features.database : local.d.features.database
    service  = try(local.environments[e].protected, false) ? local.features.service : local.d.features.service
    backup   = try(local.environments[e].protected, false) ? local.features.backup : local.d.features.backup
  } }

  aws_settings = {
    account_email = try(local.c.aws.account_email, local.d.aws.account_email)
    # Set an account to null to remove it.
    accounts         = { for k, a in merge(local.d.aws.accounts, try(local.c.aws.accounts, {})) : k => a if a != null }
    roles            = merge(local.d.aws.roles, try(local.c.aws.roles, {}))
    friendly_sign_in = try(local.c.aws.friendly_sign_in, local.d.aws.friendly_sign_in)
  }
  root_signin_alert = merge(local.d.aws.root_signin_alert, try(local.c.aws.root_signin_alert, {}))

  github = merge(local.d.github, try(local.c.github, {}), {
    org_settings = merge(local.d.github.org_settings, try(local.existing.org_settings, {}), try(local.c.github.org_settings, {}))
    # An existing org keeps its settings until org_settings is in the config.
    manage_org_settings    = !local.existing_setup || try(local.c.github.org_settings, null) != null
    merge                  = merge(local.d.github.merge, try(local.c.github.merge, {}))
    default_branch_ruleset = merge(local.d.github.default_branch_ruleset, try(local.c.github.default_branch_ruleset, {}))
    tag_ruleset            = merge(local.d.github.tag_ruleset, try(local.c.github.tag_ruleset, {}))
    repos                  = merge(local.d.github.repos, try(local.c.github.repos, {}))
  })

  ci_settings = merge(local.d.ci, try(local.c.ci, {}))
  ci_repo     = try("${local.github.org}/${local.ci_settings.repo}", null)
  # Every CI role, in every account.
  ci_role_name_pattern = "aws-*-terraform-*-role"
  # The start of GitHub's OIDC subject: "repo:<org>/<repo>", or with immutable
  # subjects "repo:<org>@<id>/<repo>@<id>".
  ci_sub = coalesce(try(local.ci_settings.oidc_subject_prefix, null), "repo:${coalesce(local.ci_repo, "-")}")
  ci = {
    repo        = local.ci_repo
    environment = local.ci_settings.environment
    plan_role   = "aws-mgmt-terraform-plan-role"
    apply_role  = "aws-mgmt-terraform-apply-role"
    # What a release signs in to the management account as. It reaches only its
    # own environments' state, never the organization.
    release_role = "aws-mgmt-terraform-release-role"
    # Each environment that deploys from release tags applies its infra from a
    # GitHub environment of its own.
    release_environments = { for e in local.release_envs : e => "${local.ci_settings.environment}-${e}" }
    # What each CI role trusts. Plan: pull requests and main. Apply: only the
    # GitHub environment that applies to that account. On GitHub Free, main and
    # release tags directly.
    plan_subjects = local.ci_repo == null ? [] : [
      "${local.ci_sub}:pull_request",
      "${local.ci_sub}:ref:refs/heads/main",
    ]
    # The plan roles also trust only these workflows, whichever run calls them.
    plan_workflows = local.ci_settings.plan_workflows
    # The only buckets a plan may open files in, besides the state's.
    plan_buckets = local.ci_settings.plan_buckets
    # What a plan never reads, in any account.
    plan_denies = [
      {
        Sid    = "NoTablesQueuesOrLogs"
        Effect = "Deny"
        Action = [
          "athena:GetQueryResults", "athena:GetQueryResultsStream",
          "dynamodb:BatchGetItem", "dynamodb:GetItem", "dynamodb:GetRecords", "dynamodb:PartiQLSelect", "dynamodb:Query", "dynamodb:Scan",
          "kinesis:GetRecords", "kinesis:SubscribeToShard",
          "logs:FilterLogEvents", "logs:GetLogEvents", "logs:GetLogObject", "logs:GetLogRecord",
          "logs:GetQueryResults", "logs:StartLiveTail", "logs:StartQuery", "logs:Unmask",
          "sqs:ReceiveMessage",
        ]
        Resource = "*"
      },
      {
        Sid      = "NoSecrets"
        Effect   = "Deny"
        Action   = ["secretsmanager:BatchGetSecretValue", "secretsmanager:GetSecretValue"]
        Resource = "*"
      },
      {
        # Where Jumpstart's modules keep keys.
        Sid      = "NoJumpstartParameters"
        Effect   = "Deny"
        Action   = ["ssm:GetParameter", "ssm:GetParameterHistory", "ssm:GetParameters", "ssm:GetParametersByPath"]
        Resource = "arn:aws:ssm:*:*:parameter/jumpstart/*"
      },
      {
        # Parameters a stack manages stay readable, unless they are encrypted.
        Sid       = "NoEncryptedParameters"
        Effect    = "Deny"
        Action    = "kms:Decrypt"
        Resource  = "*"
        Condition = { StringLike = { "kms:ViaService" = ["secretsmanager.*.amazonaws.com", "ssm.*.amazonaws.com"] } }
      },
    ]
    # The apply roles too, with strict or a list of the client's own. Without,
    # they accept every job of those environments, and releases sign in to the
    # management account with its apply role.
    apply_workflows   = local.strict || can(local.c.ci.apply_workflows) ? local.ci_settings.apply_workflows : []
    apply_subjects    = concat(local.ci_main_subjects, local.strict ? [] : local.ci_all_release_subjects)
    release_workflows = local.ci_settings.apply_workflows
    release_subjects  = local.ci_all_release_subjects
    # State keys end in the environment (envs/prod, services/api/prod).
    release_state_keys = [for e in local.release_envs : "*/${e}/*"]
    # Every account has a plan and an apply role, named by its scope. The
    # management account's come from aws-bootstrap.
    accounts = { for k, a in local.accounts : k => {
      scope      = a.scope
      plan_role  = "aws-${a.scope}-terraform-plan-role"
      apply_role = "aws-${a.scope}-terraform-apply-role"
    } }
    stacksets = local.ci_repo == null ? {} : {
      for s in distinct([for a in local.accounts : a.scope if a.ou != "Root" && a.account_id == null]) : s => {
        name       = "aws-${s}-terraform-ci-stackset"
        plan_role  = "aws-${s}-terraform-plan-role"
        apply_role = "aws-${s}-terraform-apply-role"
        ous        = sort(distinct([for a in local.accounts : a.ou if a.scope == s && a.ou != "Root"]))
        # In a release environment's account, only its releases apply.
        apply_subjects = contains(local.release_envs, s) ? local.ci_release_subjects[s] : local.ci_main_subjects
      }
    }
    # The same roles in accounts the client already had, one StackSet each.
    adopted = local.ci_repo == null ? {} : { for k, a in local.accounts : a.scope => {
      plan_role      = "aws-${a.scope}-terraform-plan-role"
      apply_role     = "aws-${a.scope}-terraform-apply-role"
      apply_subjects = contains(local.release_envs, a.scope) ? local.ci_release_subjects[a.scope] : local.ci_main_subjects
      github_oidc    = a.github_oidc
    } if a.account_id != null }
    # The nightly drift check's settings.
    drift = local.drift
    # The client's GitHub access app (github.com/jumpstartsf/github-access-app), and
    # the jobs that may ask it to release or to open access pull requests.
    github_access = {
      name             = local.github_access_name
      release_subjects = flatten([for name in local.tag_deploy_repos : local.main_job_subjects[name][local.releases_in.environment]])
      access_subjects  = try(local.main_job_subjects[local.ci_settings.repo]["access"], [])
      # Jumpstart's one role: where it may read GitHub (jumpstart.read_github), and where it
      # may open pull requests (jumpstart.open_pull_requests), which takes reading.
      readers  = local.jumpstart_reads_github ? local.jumpstart_role : []
      partners = local.jumpstart.open_pull_requests == true ? local.jumpstart_role : []
      # Your own machines that run CI jobs: name -> certificate.
      machines = local.runner_certificates
      # The labels of the jobs each may run.
      machine_labels = { for name in keys(local.runner_certificates) : name => sort([
        for p in try(keys(local.onprem_machines[name].pools), local.orchard_pools) : "jumpstart-${p}"
      ]) }
      # The access portal's server: name -> certificate.
      portal = { for name, c in { access-portal = try(tostring(local.cloudflare.access_portal.certificate), null) } : name => c if c != null }
      # The SIEM's collector: a role in the logs account (docs/siem.md).
      siem_role = local.siem_on && local.github.org != null ? local.siem_collector_role : null
    }
  }
  github_access_name = "aws-mgmt-github-access"
  # What a job of a repo signs in to AWS as, in an environment that deploys from
  # main. On GitHub Free only public repos have those, so main itself too.
  main_job_subjects = { for name in keys(local.github.repos) : name => { for env in [local.releases_in.environment, "access"] : env => [
    for from in concat(
      local.trust_environments || try(local.github.repos[name].visibility, "private") == "public" ? ["environment:${env}"] : [],
      local.trust_refs ? ["ref:refs/heads/main"] : [],
    ) : "${name == try(local.ci_settings.repo, null) ? local.ci_sub : "repo:${coalesce(local.github.org, "-")}/${name}"}:${from}"
  ] } }
  # GitHub Free has no environments in private repos, so there the roles trust
  # main and the release tags themselves. During a move to a paid plan they
  # trust both (docs/github-plans.md).
  trust_environments = local.github.plan != "free"
  trust_refs         = !local.trust_environments || local.github.moving_from_free
  ci_main_subjects = local.ci_repo == null ? [] : concat(
    local.trust_environments ? ["${local.ci_sub}:environment:${local.ci_settings.environment}"] : [],
    local.trust_refs ? ["${local.ci_sub}:ref:refs/heads/main"] : [],
  )
  ci_all_release_subjects = distinct(flatten([for e in local.release_envs : local.ci_release_subjects[e]]))
  ci_release_subjects = { for e in local.release_envs : e => local.ci_repo == null ? [] : concat(
    local.trust_environments ? ["${local.ci_sub}:environment:${local.ci_settings.environment}-${e}"] : [],
    local.trust_refs ? [for p in local.github.tag_ruleset.patterns : "${local.ci_sub}:ref:refs/tags/${p}"] : [],
  ) }

  # ---- CI runners ------------------------------------------------------------
  # The label each class of job runs on (docs/runners.md). A class with no
  # label runs on GitHub-hosted runners.
  runners_in = merge(local.d.ci.runners, try(local.c.ci.runners, {}), {
    classes   = merge(local.d.ci.runners.classes, try(local.c.ci.runners.classes, {}))
    codebuild = merge(local.d.ci.runners.codebuild, try(local.c.ci.runners.codebuild, {}))
    onprem    = merge(local.d.ci.runners.onprem, try(local.c.ci.runners.onprem, {}))
  })
  # check and plan are the parts of light and terraform that change nothing.
  runner_classes    = ["light", "check", "terraform", "plan", "docker", "build"]
  runner_packages   = ["github", "github-onprem", "hybrid"]
  runners_codebuild = local.runners_in.package == "hybrid"
  runners_onprem    = contains(["github-onprem", "hybrid"], local.runners_in.package)
  runners_connected = local.runners_codebuild && try(local.runners_in.codebuild.connected, false) == true
  # CodeBuild's label holds the run ID and attempt, which replace {0} and {1}.
  codebuild_projects = local.runners_codebuild ? {
    light = {
      name             = "aws-shared-ci-light-cb"
      log_group        = "aws-shared-ci-light-logs"
      compute_type     = tostring(local.runners_in.codebuild.compute_type)
      environment_type = tostring(local.runners_in.codebuild.environment_type)
      image            = tostring(local.runners_in.codebuild.image)
    }
  } : {}
  onprem_pools = { for name, p in local.runners_in.onprem.pools : name => {
    label         = "jumpstart-${name}"
    os            = try(tostring(p.os), "linux")
    runtime       = try(tostring(p.runtime), try(tostring(p.os), "linux") == "macos" ? "tart" : "vetu")
    image         = try(tostring(p.image), null)
    cpu           = try(tonumber(p.cpu), try(tostring(p.runtime), null) == "docker" ? 2 : 4)
    memory_mb     = try(tonumber(p.memory_mb), try(tostring(p.runtime), null) == "docker" ? 3072 : 8192)
    disk_gb       = try(tonumber(p.disk_gb), 50)
    idle          = try(tonumber(p.idle), 1)
    max           = try(tonumber(p.max), 2)
    worker_labels = { for k, v in try(p.worker_labels, {}) : k => tostring(v) }
  } }
  # The machines behind the docker pools.
  onprem_machines = { for name, m in local.runners_in.onprem.machines : name => {
    os          = try(tostring(m.os), "linux")
    certificate = try(tostring(m.certificate), null)
    # Whether its jobs may reach the network it is on.
    local_network = try(tobool(m.local_network), false)
    pools = { for p in try(tolist(m.pools), [for n, p in local.onprem_pools : n if p.runtime == "docker"]) : p => {
      cpu       = try(local.onprem_pools[p].cpu, null)
      memory_mb = try(local.onprem_pools[p].memory_mb, null)
      idle      = try(tonumber(m.idle), min(try(local.onprem_pools[p].idle, 1), try(tonumber(m.max), 1000)))
      max       = try(tonumber(m.max), local.onprem_pools[p].max, null)
    } }
  } }
  # The machines that sign in to the GitHub access app for their runners' tokens.
  runner_certificates = { for name, c in merge(
    { for name, m in local.onprem_machines : name => m.certificate },
    { orchard = local.runners_in.onprem.controller_certificate },
  ) : name => c if c != null && local.runners_onprem }
  # Settings from before that name a GitHub App of their own instead.
  runner_app = local.runners_in.onprem.github_app_id != null && local.runners_in.onprem.github_app_installation_id != null
  # The commands to run on each machine (runners/docker/README.md). They work
  # in PowerShell and in a Mac or Linux shell. The github stack puts the machine's
  # line in place of <access>, which AWS makes when the certificate is applied.
  runner_controller = "jumpstart-runner-controller"
  runner_machines = { for name, m in local.onprem_machines : name => merge(m, {
    build = "docker build --pull -t ${local.runner_controller} -f docker/controller.Dockerfile https://github.com/jumpstartsf/modules.git#v1:runners"
    key   = "docker run --rm -v \"$HOME/.jumpstart-runners:/config\" --entrypoint python3 ${local.runner_controller} /app/machine.py new /config ${name}"
    run = join(" ", concat(
      ["docker run -d --name ${local.runner_controller} --restart unless-stopped --stop-timeout 60",
        "-v /var/run/docker.sock:/var/run/docker.sock -v \"$HOME/.jumpstart-runners:/config:ro\" ${local.runner_controller}",
        "--org ${coalesce(local.github.org, "-")}",
        m.certificate == null && local.runner_app ? "--app ${local.runners_in.onprem.github_app_id} --installation ${local.runners_in.onprem.github_app_installation_id}" : "--access \"<access>\"",
      "--machine ${name}"], m.local_network ? ["--local-network"] : [],
      [for p, s in m.pools : "--pool \"${p}:cpu=${coalesce(s.cpu, 0)},memory_mb=${coalesce(s.memory_mb, 0)},idle=${s.idle},max=${coalesce(s.max, 0)}\""],
    ))
  }) }
  # Pools that need the Orchard controller: every one but a docker pool.
  orchard_pools        = [for name, p in local.onprem_pools : name if p.runtime != "docker"]
  runner_labels_onprem = local.runners_onprem && try(local.runners_in.onprem.connected, false) == true ? { for c, pool in local.runners_in.onprem.classes : c => "jumpstart-${pool}" if pool != null } : {}
  # Public repos only get labels that never point at the client's own machines.
  runner_labels_public = merge(
    local.runners_connected ? { for c, p in local.codebuild_projects : c => "codebuild-${p.name}-{0}-{1}" } : {},
    { for c, l in local.runners_in.classes : c => tostring(l) if l != null },
  )
  runner_labels = merge(local.runner_labels_onprem, local.runner_labels_public)
  runners = {
    package = local.runners_in.package
    labels  = local.runner_labels
    # The ci-runners stack builds this in the shared-ci account.
    codebuild = local.runners_codebuild ? {
      account            = "shared-ci"
      connection         = "aws-shared-ci-github-conn"
      role               = "aws-shared-ci-runner-role"
      connected          = local.runners_connected
      github_org         = local.github.org
      repositories       = sort(keys(local.github.repos))
      projects           = local.codebuild_projects
      log_retention_days = tonumber(local.runners_in.codebuild.log_retention_days)
    } : null
    # What the on-prem bridge reads (runners/onprem).
    onprem = local.runners_onprem ? {
      orchard_url                = local.runners_in.onprem.orchard_url
      github_org                 = local.github.org
      github_app_id              = local.runners_in.onprem.github_app_id
      github_app_installation_id = local.runners_in.onprem.github_app_installation_id
      pools                      = local.onprem_pools
      controller_certificate     = local.runners_in.onprem.controller_certificate
      machines                   = local.runner_machines
    } : null
  }

  cloudflare = merge(local.d.cloudflare, try(local.c.cloudflare, {}), {
    zone_security = merge(local.d.cloudflare.zone_security, try(local.existing.zone_security, {}), try(local.c.cloudflare.zone_security, {}))
    roles         = { for k, v in merge(local.d.cloudflare.roles, try(local.c.cloudflare.roles, {})) : k => v if v != null }
    access_apps   = merge(local.d.cloudflare.access_apps, try(local.c.cloudflare.access_apps, {}))
    access_portal = merge(local.d.cloudflare.access_portal, try(local.c.cloudflare.access_portal, {}))
  })

  # ---- people and grants ---------------------------------------------------

  # A Jumpstart engineer is active only while the client allows it and they
  # hold a grant that hasn't expired (docs/monitoring.md).
  people = [for p in try(local.c.people, []) : {
    email       = lower(p.email)
    given_name  = p.given_name
    family_name = p.family_name
    github      = try(tostring(p.github), null)
    teams       = try(tolist(p.teams), [])
    jumpstart   = try(p.jumpstart, false) == true
    declared    = try(p.status, "active")
    status = (
      try(p.jumpstart, false) != true ? try(p.status, "active")
      : local.jumpstart.engineer_access == true && contains(local.active_grant_people, lower(p.email)) ? try(p.status, "active")
      : "suspended"
    )
  }]
  active_people = { for p in local.people : p.email => p if p.status == "active" }

  # One line per grant; docs/access-requests.md.
  grants = [for i, g in try(local.c.grants, []) : {
    index   = i
    person  = lower(g.person)
    system  = try(tostring(g.system), "aws")
    scope   = tostring(g.scope)
    role    = tostring(g.role)
    expires = tostring(g.expires)
    ticket  = try(tostring(g.ticket), "")
  }]
  # A grant counts until the end of its expiry day (UTC).
  active_grants = [
    for g in local.grants : g
    if try(timecmp(plantimestamp(), "${g.expires}T23:59:59Z") < 0, false)
  ]
  active_grant_people = distinct([for g in local.active_grants : g.person])
  aws_grants          = [for g in local.grants : g if g.system == "aws"]
  active_aws_grants   = [for g in local.active_grants : g if g.system == "aws"]

  # ---- scopes and accounts -------------------------------------------------

  env_names      = keys(local.environments)
  protected_envs = [for k, e in local.environments : k if try(e.protected, false)]
  scopes         = concat(local.env_names, ["shared", "security", "mgmt"])
  scope_display = merge(
    { for e in local.env_names : e => replace(title(replace(e, "-", " ")), " ", "") },
    { shared = "Shared", security = "Security", mgmt = "Org" },
  )

  # ---- releases ----------------------------------------------------------------
  # docs/releases.md
  releases_in  = merge(local.d.releases, try(local.c.releases, {}))
  deploys_from = { for k, e in local.environments : k => try(e.deploys_from, try(e.protected, false) ? "release" : "main") }
  main_envs    = sort([for k, v in local.deploys_from : k if v == "main"])
  release_envs = sort([for k, v in local.deploys_from : k if v == "release"])
  release_source = (local.releases_in.source_env != null ? local.releases_in.source_env
  : length(local.main_envs) == 1 ? local.main_envs[0] : null)

  adopted_ou  = "Adopted"
  adopted_ids = [for e in local.environments : tostring(e.account_id) if try(e.account_id, null) != null]
  bad_adopted = concat(
    length(local.adopted_ids) > 0 && !local.existing_setup ? ["account_id needs existing_setup: true"] : [],
    [for id in local.adopted_ids : "account_id ${id} must be 12 digits, in quotes" if !can(regex("^[0-9]{12}$", id))],
    length(local.adopted_ids) == length(distinct(local.adopted_ids)) ? [] : ["each environment needs an account of its own"],
    flatten([for k, e in local.environments : [for key in ["guardrails", "github_oidc"] : "${k}: ${key} only goes with account_id" if can(e[key])] if try(e.account_id, null) == null]),
    flatten([for k, e in local.environments : [for key in ["guardrails", "github_oidc"] : "${k}: ${key} must be true or false" if !contains([true, false], try(e[key], false))]]),
  )

  # Accounts tied to a network mode, feature or runner package exist only with
  # it.
  accounts_base = merge(
    { for k, a in local.aws_settings.accounts : k => {
      key    = k
      name   = "${local.prefix}-${k}"
      scope  = a.scope
      ou     = a.ou
      create = try(a.create, true)
      # Only an environment runs in an account the client already had.
      account_id  = null
      guardrails  = true
      github_oidc = false
      } if try(a.network_mode, local.network.mode) == local.network.mode
      && (try(a.feature, null) == null || try(local.features.org[a.feature], false) == true)
    && (try(a.runners, null) == null || (a.runners == "codebuild" && local.runners_codebuild)) },
    { for e, env in local.environments : "${e}-workloads" => {
      key    = "${e}-workloads"
      name   = "${local.prefix}-${e}-workloads"
      scope  = e
      create = true
      # An account the client already had stays in its unit until guardrails is
      # true, then moves under Adopted. Workloads would give it StackSets it has
      # its own copy of.
      ou = (try(env.account_id, null) == null ? "Workloads/${local.scope_display[e]}"
      : try(env.guardrails, false) == true ? "${local.adopted_ou}/${local.scope_display[e]}" : "Root")
      account_id  = try(tostring(env.account_id), null)
      guardrails  = try(env.account_id, null) == null || try(env.guardrails, false) == true
      github_oidc = try(env.github_oidc, false) == true
    } },
  )
  accounts = { for k, a in local.accounts_base : k => merge(a, {
    email = replace(replace(local.aws_settings.account_email, "{account}", a.name), "{domain}", local.client.domain)
  }) }

  # OUs that start empty: Suspended (denies everything, for accounts on their
  # way out), Sandbox, and PolicyStaging (to try policies first).
  ou_paths = distinct(concat(
    [for a in local.accounts : a.ou if a.ou != "Root"],
    [for ou in local.features.org.extra_ous : tostring(ou)],
    try(local.c.aws.sandbox_ou, false) || local.sandbox_on ? ["Sandbox"] : [],
  ))
  top_ous = sort(distinct([for p in local.ou_paths : split("/", p)[0]]))
  child_ous = {
    for p in local.ou_paths : p => { parent = split("/", p)[0], name = split("/", p)[1] }
    if length(split("/", p)) == 2
  }

  scope_accounts = { for s in local.scopes : s => sort([for k, a in local.accounts : k if a.scope == s]) }

  # ---- access pairs -> groups, permission sets, assignments ----------------

  break_glass_scopes = concat(local.protected_envs, ["mgmt"])

  team_pairs = flatten([
    for team, a in local.access : [
      for scope, role in try(a.aws, {}) : { team = team, scope = scope, role = role }
    ]
  ])
  all_pairs = distinct(concat(
    [for p in local.team_pairs : { scope = p.scope, role = p.role }],
    [for g in local.aws_grants : { scope = g.scope, role = g.role }],
    # Break-glass admin exists in every protected environment and the management
    # account, empty until a grant.
    [for e in local.break_glass_scopes : { scope = e, role = "admin" }],
  ))
  pairs = [
    for p in local.all_pairs : p
    if contains(local.scopes, p.scope) && contains(keys(local.aws_settings.roles), p.role)
  ]

  # A permission set is named after its access group (aws-prod-readonly ->
  # aws-prod-readonly-ps), or with aws.friendly_sign_in after what it is:
  # Prod-RO. The AWS sign-in page shows this name and nothing else. Admin
  # that only a grant gives is Temporary-Admin.
  friendly_sign_in = local.aws_settings.friendly_sign_in == true
  friendly_names = { for p in concat(local.pairs, [{ scope = "sandbox", role = local.sandbox_in.role }]) : "${p.scope}/${p.role}" => join("-", concat(
    [lookup(merge(local.scope_display, { mgmt = "Management", sandbox = "Sandbox" }), p.scope, p.scope)],
    contains(local.break_glass_scopes, p.scope) && p.role == "admin" ? ["Temporary"] : [],
    [replace(try(local.aws_settings.roles[p.role].display, p.role), "/[^\\w+=,.@-]+/", "-")],
  )) if local.friendly_sign_in }
  # A name two roles would share stays technical, and is refused below. In the
  # management account that is readonly beside view, which sees the same.
  shared_names = distinct([for n in values(local.friendly_names) : n if length([for m in values(local.friendly_names) : m if lower(m) == lower(n)]) > 1])
  sign_in_names = { for p in concat(local.pairs, [{ scope = "sandbox", role = local.sandbox_in.role }]) : "${p.scope}/${p.role}" => (
    local.friendly_sign_in && !contains(local.shared_names, try(local.friendly_names["${p.scope}/${p.role}"], ""))
    ? local.friendly_names["${p.scope}/${p.role}"] : "aws-${p.scope}-${p.role}-ps"
  ) }

  # monitoring_hub can name one either way.
  technical_names = { for p in local.pairs : "aws-${p.scope}-${p.role}-ps" => local.sign_in_names["${p.scope}/${p.role}"] }

  permission_sets = { for p in local.pairs : local.sign_in_names["${p.scope}/${p.role}"] => {
    scope       = p.scope
    role        = p.role
    group       = "aws-${p.scope}-${p.role}"
    protected   = contains(local.protected_envs, p.scope)
    break_glass = contains(local.break_glass_scopes, p.scope) && p.role == "admin"
    policies    = local.aws_settings.roles[p.role].policies
    session = (contains(local.break_glass_scopes, p.scope)
      ? try(local.aws_settings.roles[p.role].protected_session, local.aws_settings.roles[p.role].session)
    : local.aws_settings.roles[p.role].session)
    # The boundary policy exists in member accounts only, and never limits
    # break-glass admin.
    boundary = (try(local.aws_settings.roles[p.role].boundary, false)
      && p.scope != "mgmt"
    && !(contains(local.protected_envs, p.scope) && p.role == "admin"))
    iam_with_boundary = try(local.aws_settings.roles[p.role].iam_with_boundary, false)
    deny_secrets      = try(local.aws_settings.roles[p.role].deny_secrets, false)
  } if length(local.scope_accounts[p.scope]) > 0 }

  groups = { for ps_name, ps in local.permission_sets : ps.group => {
    permission_set = ps_name
    description    = "${local.aws_settings.roles[ps.role].display} in ${ps.scope} (managed by Jumpstart)"
    members = sort(distinct(concat(
      flatten([
        for email, person in local.active_people : [
          for team in person.teams : email
          if try(local.access[team].aws[ps.scope], null) == ps.role
        ]
      ]),
      [
        for g in local.active_aws_grants : g.person
        if g.scope == ps.scope && g.role == ps.role && contains(keys(local.active_people), g.person)
      ],
    )))
  } }

  assignments = merge([
    for ps_name, ps in local.permission_sets : {
      for acct in local.scope_accounts[ps.scope] : "${ps.group}/${acct}" => {
        group          = ps.group
        permission_set = ps_name
        account        = acct
      }
    }
  ]...)

  # ---- sandbox accounts (docs/sandbox.md) ------------------------------------
  # One account per person, that only its owner can use. An account that exists
  # is kept when its owner leaves, assigned to nobody.

  sandbox_in = local.features.sandbox
  sandbox_on = local.sandbox_in.enabled == true
  sandbox_people = [for i, p in local.people : {
    email = p.email
    # Part of the account's root address, so it never changes.
    name = try(tostring(local.c.people[i].sandbox.name), trim(replace(split("@", p.email)[0], "/[^a-z0-9]+/", "-"), "-"))
    active = (local.sandbox_on && p.status == "active" && !p.jumpstart && try(local.c.people[i].sandbox, true) != false
    && (try(local.c.people[i].sandbox, null) != null || length(setintersection(p.teams, local.sandbox_in.teams)) > 0))
    budget_usd = try(local.c.people[i].sandbox.budget_usd, local.sandbox_in.budget_usd)
    # null on the person means never.
    delete_after_days = try(local.c.people[i].sandbox.delete_after_days, local.sandbox_in.delete_after_days)
    valid             = try(local.c.people[i].sandbox, true) == null || can(tobool(try(local.c.people[i].sandbox, true))) || can(keys(local.c.people[i].sandbox))
    unknown = [
      for k in try(keys(local.c.people[i].sandbox), []) : k if !contains(["name", "budget_usd", "delete_after_days"], k)
    ]
  }]
  # Grouped by name, so a clash reaches bad_sandbox instead of failing here.
  sandbox_by_name = { for s in local.sandbox_people : s.name => s... }
  sandbox_accounts = { for name, group in local.sandbox_by_name : "sandbox-${name}" => {
    name   = "${local.prefix}-sandbox-${name}"
    owner  = group[0].email
    active = group[0].active
    email  = replace(replace(local.aws_settings.account_email, "{account}", "${local.prefix}-sandbox-${name}"), "{domain}", local.client.domain)
    budget = {
      name      = "aws-sandbox-${name}-budget"
      limit_usd = try(tonumber(group[0].budget_usd), 0)
    }
    delete_after_days = try(tonumber(group[0].delete_after_days), null)
  } }
  # The nightly cleanup and its two roles. Null: off.
  sandbox_cleanup = local.ci_repo == null || alltrue([for a in values(local.sandbox_accounts) : a.delete_after_days == null]) ? null : {
    role          = "aws-sandbox-cleanup-role"
    mgmt_role     = "aws-mgmt-sandbox-cleanup-role"
    stackset      = "aws-sandbox-cleanup-stackset"
    subjects      = local.ci_main_subjects
    state_prefix  = "sandbox-cleanup/" # in the state bucket
    warn_days     = local.sandbox_in.warn_days
    keep_max_days = local.sandbox_in.keep_max_days
    keep_tag      = "jumpstart:keep-until"
  }
  sandbox_owners = { for k, a in local.sandbox_accounts : k => a.owner if a.active }
  sandbox_permission_sets = length(local.sandbox_owners) == 0 || !contains(keys(local.aws_settings.roles), local.sandbox_in.role) ? {} : {
    (local.sign_in_names["sandbox/${local.sandbox_in.role}"]) = {
      scope             = "sandbox"
      role              = local.sandbox_in.role
      group             = null # assigned person by person, each to their own account
      protected         = false
      break_glass       = false
      policies          = local.aws_settings.roles[local.sandbox_in.role].policies
      session           = local.aws_settings.roles[local.sandbox_in.role].session
      boundary          = true
      iam_with_boundary = try(local.aws_settings.roles[local.sandbox_in.role].iam_with_boundary, false)
      deny_secrets      = try(local.aws_settings.roles[local.sandbox_in.role].deny_secrets, false)
    }
  }
  bad_sandbox = concat(
    contains([true, false], local.sandbox_in.enabled) ? [] : ["features.sandbox.enabled must be true or false"],
    !local.sandbox_on ? [] : concat(
      contains(local.env_names, "sandbox") ? ["an environment is named sandbox, which these accounts use: rename it or set features.sandbox.enabled: false"] : [],
      contains(keys(local.accounts), "mgmt") ? [] : ["features.sandbox needs the mgmt account, which holds the budgets"],
      [for t in local.sandbox_in.teams : "features.sandbox.teams: ${t} is not a team under access" if !contains(keys(local.access), t)],
      contains(keys(local.aws_settings.roles), local.sandbox_in.role) ? [] : ["features.sandbox.role: ${local.sandbox_in.role} is not a key of aws.roles"],
      length(local.sandbox_in.alert_percents) <= 4 && alltrue([for p in local.sandbox_in.alert_percents : try(p > 0 && p < 100, false)]) ? [] : ["features.sandbox.alert_percents must be up to 4 numbers between 0 and 100"],
      [for k in ["warn_days", "keep_max_days"] : "features.sandbox.${k} must be a whole number of days, 1 or more" if !try(local.sandbox_in[k] >= 1 && floor(local.sandbox_in[k]) == local.sandbox_in[k], false)],
      flatten([for s in local.sandbox_people : [for problem in concat(
        s.valid ? [] : ["sandbox must be true, false or { budget_usd, delete_after_days, name }"],
        [for k in s.unknown : "sandbox.${k} is not a setting; use name, budget_usd or delete_after_days"],
        can(regex("^[a-z0-9]([a-z0-9-]{0,22}[a-z0-9])?$", s.name)) ? [] : ["the sandbox name ${s.name} must be 1-24 lowercase letters, digits or dashes; set sandbox: { name: ... }"],
        try(tonumber(s.budget_usd) >= 1, false) ? [] : ["the sandbox budget_usd must be a number, 1 or more"],
        s.delete_after_days == null || try(tonumber(s.delete_after_days) >= 1 && floor(tonumber(s.delete_after_days)) == tonumber(s.delete_after_days), false) ? [] : ["the sandbox delete_after_days must be a whole number of days, 1 or more, or null for never"],
        length(local.sandbox_by_name[s.name]) == 1 ? [] : ["the sandbox name ${s.name} is also ${join(", ", [for o in local.sandbox_by_name[s.name] : o.email if o.email != s.email])}'s; set sandbox: { name: ... } on the newer person"],
        # AWS's limit on an account's root address.
        length(local.sandbox_accounts["sandbox-${s.name}"].email) <= 64 ? [] : ["the account address ${local.sandbox_accounts["sandbox-${s.name}"].email} is over AWS's 64 characters; set a shorter sandbox: { name: ... }"],
      ) : "${s.email}: ${problem}"] if s.active]),
    ),
  )

  # ---- golden paths: ECS services and Postgres ------------------------------
  # One entry per environment a service or database runs in, keyed
  # "<env>/<name>", with every default filled in.

  gp_svc   = merge(local.d.golden_paths.ecs_service, try(local.c.golden_paths.ecs_service, {}))
  gp_db    = merge(local.d.golden_paths.postgres, try(local.c.golden_paths.postgres, {}))
  gp_redis = merge(local.d.golden_paths.redis, try(local.c.golden_paths.redis, {}))
  gp_site  = merge(local.d.golden_paths.pages_site, try(local.c.golden_paths.pages_site, {}))
  gp_cf    = merge(local.d.golden_paths.cloudflare_app, try(local.c.golden_paths.cloudflare_app, {}))

  # Every service. services_in holds the ECS ones, cf_apps_in the ones on
  # Cloudflare Workers, tunnel_services_in the apps on the client's own machines.
  services_all = merge(local.d.services, local.orchard_service, {
    for name, s in try(local.c.services, {}) : name => merge(try(local.orchard_service[name], {}), s)
  })
  services_in        = { for name, s in local.services_all : name => s if !contains(["tunnel", "cloudflare"], try(s.type, "ecs-service")) }
  cf_apps_in         = { for name, s in local.services_all : name => s if try(s.type, "ecs-service") == "cloudflare" }
  tunnel_services_in = { for name, s in local.services_all : name => s if try(s.type, "ecs-service") == "tunnel" }
  databases_in       = merge(local.d.databases, try(local.c.databases, {}))
  caches_in          = merge(local.d.caches, try(local.c.caches, {}))
  # The services a repo's workflow deploys, by name: their code's repo and the
  # environments they run in.
  deployed = { for name, s in merge(local.services_in, local.cf_apps_in) : name => {
    repo = try(s.repo, local.ci_settings.repo)
    envs = try(s.envs, local.env_names)
  } }

  # DNS: <name>.<domain> in protected environments, <name>.<env>.<domain> in
  # others.
  env_subdomain = { for k, e in local.environments : k => try(e.subdomain, k == "prod" ? "" : k) }

  databases = merge(concat([{}], [
    for name, d in local.databases_in : {
      for env in try(d.envs, local.env_names) : "${env}/${name}" => {
        name           = name
        env            = env
        protected      = contains(local.protected_envs, env)
        features       = local.env_features[env].database
        mode           = try(d.env_overrides[env].mode, d.mode, local.gp_db.mode)
        version        = tostring(try(d.env_overrides[env].version, d.version, local.gp_db.version))
        size           = try(d.env_overrides[env].size, d.size, local.gp_db.size)
        storage_gb     = try(d.env_overrides[env].storage_gb, d.storage_gb, local.gp_db.storage_gb)
        max_storage_gb = try(d.env_overrides[env].max_storage_gb, d.max_storage_gb, local.gp_db.max_storage_gb)
        acu = {
          # A protected database never pauses.
          min = (contains(local.protected_envs, env)
            ? max(0.5, try(d.env_overrides[env].acu.min, d.acu.min, local.gp_db.acu.min))
          : try(d.env_overrides[env].acu.min, d.acu.min, local.gp_db.acu.min))
          max = try(d.env_overrides[env].acu.max, d.acu.max, local.gp_db.acu.max)
        }
        # Protected databases always have deletion protection, a final snapshot
        # and their own KMS key.
        deletion_protection   = contains(local.protected_envs, env)
        final_snapshot        = contains(local.protected_envs, env)
        customer_key          = contains(local.protected_envs, env)
        multi_az              = try(d.env_overrides[env].multi_az, local.env_features[env].database.multi_az)
        backup_retention_days = local.env_features[env].database.backup_days
        insights              = local.env_features[env].database.insights
        monitoring_seconds    = local.env_features[env].database.monitoring_seconds
        readers               = try(d.env_overrides[env].readers, d.readers, local.env_features[env].database.readers)
        # Resources with this tag are backed up by the environment's plan.
        backup_tag      = local.env_features[env].backup.plan ? { backup = "jumpstart" } : {}
        db_name         = replace(name, "-", "_")
        identifier      = "aws-${env}-${name}-rds"
        subnet_group    = "aws-${env}-${name}-dbsubnet"
        parameter_group = "aws-${env}-${name}-dbparams"
        security_group  = "aws-${env}-${name}-db-sg"
        kms_alias       = "alias/aws-${env}-${name}-kms"
        monitoring_role = "aws-${env}-${name}-rdsmon-role"
      }
    }
  ])...)

  caches = merge(concat([{}], [
    for name, c in local.caches_in : {
      for env in try(c.envs, local.env_names) : "${env}/${name}" => {
        name      = name
        env       = env
        protected = contains(local.protected_envs, env)
        version   = tostring(try(c.env_overrides[env].version, c.version, local.gp_redis.version))
        size      = try(c.env_overrides[env].size, c.size, local.gp_redis.size)
        eviction  = try(c.env_overrides[env].eviction, c.eviction, local.gp_redis.eviction)
        # Two or more: copies in separate zones, with automatic failover.
        copies = try(c.env_overrides[env].copies, c.copies, contains(local.protected_envs, env) ? 2 : 1)
        # Protected caches may hold queued work: a daily snapshot, and a last one.
        snapshot_days   = contains(local.protected_envs, env) ? 7 : 0
        final_snapshot  = contains(local.protected_envs, env)
        alarms          = local.env_features[env].service.alarms
        identifier      = "aws-${env}-${name}-redis"
        subnet_group    = "aws-${env}-${name}-cachesubnet"
        parameter_group = "aws-${env}-${name}-cacheparams"
        security_group  = "aws-${env}-${name}-cache-sg"
        secret_prefix   = "aws-${env}-${name}-redis"
        alarm_name      = "aws-${env}-${name}-redis-memory-alarm"
      }
    }
  ])...)

  scale_raw = merge(concat([{}], [
    for name, s in local.services_in : {
      for env in try(s.envs, local.env_names) : "${env}/${name}" => merge(
        local.gp_svc.scale,
        contains(local.protected_envs, env) ? { min = local.features.service.min_tasks } : {},
        try(s.scale, {}),
        try(s.env_overrides[env].scale, {}),
      )
    }
  ])...)

  services = merge(concat([{}], [
    for name, s in local.services_in : {
      for env in try(s.envs, local.env_names) : "${env}/${name}" => {
        name      = name
        env       = env
        type      = try(s.type, "ecs-service")
        protected = contains(local.protected_envs, env)
        # Its admins may manage the image registry.
        admin_permission_set = lookup(local.sign_in_names, "${env}/admin", null)
        port                 = try(s.env_overrides[env].port, s.port, local.gp_svc.port)
        health_check         = try(s.env_overrides[env].health_check, s.health_check, local.gp_svc.health_check)
        cpu                  = try(s.env_overrides[env].cpu, s.cpu, local.gp_svc.cpu)
        memory               = try(s.env_overrides[env].memory, s.memory, local.gp_svc.memory)
        architecture         = try(s.env_overrides[env].architecture, s.architecture, local.gp_svc.architecture)
        log_retention = try(s.env_overrides[env].log_retention_days, s.log_retention_days, (
          contains(local.protected_envs, env) ? local.features.logs.app_retention_days : local.gp_svc.log_retention_days
        ))
        # The scale sets a minimum in protected environments; a service's own
        # scale settings win.
        scale = merge(local.scale_raw["${env}/${name}"], {
          max = (can(s.env_overrides[env].scale.max) || can(s.scale.max)
            ? local.scale_raw["${env}/${name}"].max
          : max(local.scale_raw["${env}/${name}"].max, local.scale_raw["${env}/${name}"].min))
        })
        scale_on_requests = local.env_features[env].service.scale_on_requests
        requests_per_task = local.env_features[env].service.requests_per_task
        deployment        = try(s.env_overrides[env].deployment, s.deployment, local.env_features[env].service.deployment)
        alarms            = local.env_features[env].service.alarms
        public            = try(s.public, true)
        database          = try(s.database, null) == null ? null : "${env}/${s.database}"
        cache             = try(s.cache, null) == null ? null : "${env}/${s.cache}"
        host = (try(local.env_subdomain[env], env) == ""
          ? "${name}.${local.client.domain}"
        : "${name}.${try(local.env_subdomain[env], env)}.${local.client.domain}")
        repo = try("${local.github.org}/${try(s.repo, local.ci_settings.repo)}", null)
        # What the deploy role trusts: the service's repo, in the GitHub
        # environment named after this one. On GitHub Free, main or release
        # tags directly.
        deploy_subjects = try([for sub in [
          try(s.repo, local.ci_settings.repo) == local.ci_settings.repo ? local.ci_sub : "repo:${local.github.org}/${s.repo}"
          ] : [for from in concat(
            local.trust_environments ? ["environment:${env}"] : [],
            !local.trust_refs ? [] : local.deploys_from[env] == "release" ? [for p in local.github.tag_ruleset.patterns : "ref:refs/tags/${p}"] : ["ref:refs/heads/main"],
          ) : "${sub}:${from}"]
        ][0], [])
        deploys_from = local.deploys_from[env]
        # A release copies the image its source environment ran.
        release_source = local.deploys_from[env] != "release" || local.release_source == null ? null : {
          env            = local.release_source
          account        = "${local.release_source}-workloads"
          ecr_repository = "aws-${local.release_source}-${name}-ecr"
        }
        # The environments that may copy images from here.
        release_pullers = [
          for re in local.release_envs : { env = re, account = "${re}-workloads", deploy_role = "aws-${re}-${name}-deploy-role" }
          if env == local.release_source && contains(try(s.envs, local.env_names), re)
        ]
        ecr_keep_images = env == local.release_source ? local.releases_in.keep_images : 30
        ecr_repository  = "aws-${env}-${name}-ecr"
        service_name    = "aws-${env}-${name}-svc"
        task_family     = "aws-${env}-${name}-task"
        log_group       = "aws-${env}-${name}-logs"
        target_group    = "aws-${env}-${name}-tg"
        alt_target_group = (try(s.env_overrides[env].deployment, s.deployment, local.env_features[env].service.deployment) == "rolling"
        ? null : "aws-${env}-${name}-alt-tg")
        alarm_prefix   = "aws-${env}-${name}"
        security_group = "aws-${env}-${name}-sg"
        task_role      = "aws-${env}-${name}-task-role"
        exec_role      = "aws-${env}-${name}-exec-role"
        deploy_role    = "aws-${env}-${name}-deploy-role"
      }
    }
  ])...)

  # One network per environment.
  networks = { for env, e in local.environments : env => {
    env       = env
    mode      = local.network.mode
    cidr      = e.cidr
    azs       = try(e.azs, contains(local.protected_envs, env) ? 3 : 2)
    vpc       = "aws-${env}-app-vpc"
    prefix    = "aws-${env}"
    flow_logs = local.features.logs.flow_logs ? { prefix = "flow" } : null
  } if local.network.mode != "none" }

  # One cluster and one load balancer per environment, shared by its services.
  ecs_platforms = { for env in distinct([for k, s in local.services : s.env]) : env => {
    env          = env
    protected    = contains(local.protected_envs, env)
    network_mode = local.network.mode
    # In vpc mode, tasks have public IPs but accept traffic only from the load
    # balancer.
    public_tasks       = local.network.mode != "hub"
    cluster            = "aws-${env}-app-ecs"
    load_balancer      = "aws-${env}-app-alb"
    security_group     = "aws-${env}-app-alb-sg"
    container_insights = local.env_features[env].service.container_insights
    # Rate limits use Cloudflare's CF-Connecting-IP header.
    waf_acl = local.env_features[env].service.waf ? "aws-${env}-app-waf" : null
    # Subscribe the on-call address to this topic.
    alerts_topic = local.env_features[env].service.alarms ? "aws-${env}-app-alerts-sns" : null
    access_logs  = local.features.logs.alb_access_logs ? { prefix = "alb/${env}" } : null
    # Blue-green and canary deploys use this role to shift traffic.
    deploy_infra_role = (anytrue([for k, s in local.services : s.deployment != "rolling" if s.env == env])
    ? "aws-${env}-app-ecsinfra-role" : null)
    certificate_domain = (try(local.env_subdomain[env], env) == ""
      ? "*.${local.client.domain}"
    : "*.${try(local.env_subdomain[env], env)}.${local.client.domain}")
  } }

  # ---- Backups and the log archive ------------------------------------------
  # Each environment with a backup plan has its own vault. Copies can go to a
  # vault in the backup account, a second region, or both.

  backup_settings = local.features.backup
  backups = { for e in local.env_names : e => {
    env             = e
    vault           = "aws-${e}-app-vault"
    vault_key_alias = "alias/aws-${e}-backup-kms"
    vault_lock      = local.env_features[e].backup.vault_lock
    plan            = "aws-${e}-app-backupplan"
    role            = "aws-${e}-app-backup-role"
    selection       = "aws-${e}-app-backupsel"
    selection_tag   = { key = "backup", value = "jumpstart" }
    daily_days      = local.env_features[e].backup.daily_days
    monthly_days    = local.env_features[e].backup.monthly_days
    copy_to_central = local.env_features[e].backup.copy_to_backup_account
    copy_region     = local.env_features[e].backup.copy_region
    region_vault    = local.env_features[e].backup.copy_region == null ? null : "aws-${e}-app-dr-vault"
    restore_testing = local.env_features[e].backup.restore_testing
    # Restore testing names allow only letters, digits and underscores.
    restore_test_plan = "aws_${replace(e, "-", "_")}_app_restoretest"
  } if local.env_features[e].backup.plan }

  # The vault in the backup account. Its lock is permanent: nobody can delete a
  # copy before max_days.
  central_vault = local.backup_settings.copy_to_backup_account ? {
    account  = "security-backup"
    name     = "aws-security-backup-vault"
    min_days = 7
    max_days = max(local.backup_settings.daily_days, local.backup_settings.monthly_days)
  } : null

  # The account that holds the logs: security-logs if there is one, otherwise
  # security-audit.
  log_account = contains(keys(local.accounts), "security-logs") ? "security-logs" : "security-audit"
  logs = merge(local.features.logs, {
    account = local.log_account
    name    = "archive" # aws-security-archive-logs-<account id>-s3
    trail   = "aws-mgmt-org-trail"
    # The trail also records who calls these functions of the management account, by the
    # start of their names. Lambda leaves calls out of it otherwise.
    record_calls = try(local.github.org, null) == null ? null : "${local.github_access_name}-"
    # The SOC 2 evidence locker (soc2.tf), in the same account, or null.
    evidence = local.evidence
    # The SIEM (siem.tf), in the same account, or null.
    siem = local.siem
  })

  # ---- Jumpstart's access (docs/monitoring.md) -------------------------------

  jumpstart = merge(local.d.jumpstart, try(local.c.jumpstart, {}))
  jumpstart_role = local.monitoring == null ? [] : [
    { role_arn = local.monitoring.console_principal, external_id = local.monitoring.external_id }
  ]
  jumpstart_reads_github = anytrue([local.jumpstart.read_github == true, local.jumpstart.open_pull_requests == true])
  jumpstart_engineers    = sort([for p in local.people : p.email if p.jumpstart])
  bad_jumpstart = concat(
    contains(["managed", "self-managed"], local.jumpstart.mode) ? [] : ["jumpstart.mode must be managed or self-managed"],
    contains([true, false], local.jumpstart.open_pull_requests) ? [] : ["jumpstart.open_pull_requests must be true or false"],
    contains([true, false], local.jumpstart.read_github) ? [] : ["jumpstart.read_github must be true or false"],
    [for k in ["read_github", "open_pull_requests"] : "jumpstart.${k} needs monitoring, because it lets in the same Jumpstart account" if local.jumpstart[k] == true && !(local.jumpstart.mode != "self-managed" && local.monitoring_in.enabled)],
    contains([true, false], local.jumpstart.engineer_access) ? [] : ["jumpstart.engineer_access must be true or false"],
    length(local.jumpstart.engineer_approvers) > 0 ? [] : ["jumpstart.engineer_approvers is empty, so nobody could approve an engineer's grant"],
    [for t in local.jumpstart.engineer_approvers : "jumpstart.engineer_approvers: unknown team ${t}" if !contains(keys(local.access), t)],
    local.jumpstart.mode != "self-managed" || !local.monitoring_in.enabled ? [] : ["jumpstart.mode is self-managed, so monitoring must stay off"],
    local.jumpstart.mode != "self-managed" || local.jumpstart.engineer_access != true ? [] : ["jumpstart.mode is self-managed, so engineer_access must stay off"],
    [for p in local.people : "${p.email}: a Jumpstart engineer gets access by grant only, so teams must be empty" if p.jumpstart && length(p.teams) > 0],
  )

  # ---- Drift (docs/drift.md) -------------------------------------------------
  drift_in = merge(local.d.drift, try(local.existing.drift, {}), try(local.c.drift, {}))
  # What the nightly check reads: who hears about it and what it leaves out.
  drift = {
    unmanaged = local.drift_in.unmanaged
    # GitHub logins the issue is assigned to.
    notify = sort(distinct([
      for e, p in local.active_people : p.github
      if try(p.github, null) != null && length(setintersection(p.teams, try(local.drift_in.notify, []))) > 0
    ]))
    ignore = [for i in local.drift_in.ignore : {
      resource   = try(tostring(i.resource), "")
      reason     = try(tostring(i.reason), "")
      attributes = try([for a in i.attributes : tostring(a)], [])
    }]
    # Terraform's own Google user, which Terraform doesn't make.
    google_admin = try(tostring(local.identity.terraform_admin), null)
  }
  bad_drift = concat(
    contains([true, false], local.drift_in.unmanaged) ? [] : ["drift.unmanaged must be true or false"],
    [for t in local.drift_in.notify : "drift.notify: unknown team ${t}" if !contains(keys(local.access), t)],
    [for n, i in local.drift.ignore : "drift.ignore, entry ${n + 1}: needs a resource and a reason" if i.resource == "" || i.reason == ""],
    [for i in local.drift.ignore : "drift.ignore: ${i.resource} would leave out everything" if i.resource != "" && replace(replace(i.resource, "*", ""), "/", "") == ""],
  )

  # ---- Monitoring (docs/monitoring.md) ---------------------------------------
  # The client's side: a read-only role, shared metrics and forwarded alerts.
  # The hub's side, only in Jumpstart's own config: what receives them.

  monitoring_in     = merge(local.d.monitoring, try(local.c.monitoring, {}))
  monitoring_hub_in = merge(local.d.monitoring_hub, try(local.c.monitoring_hub, {}))
  monitoring_hub_names = {
    reader_role   = "aws-security-monitoring-reader-role"
    sink          = "aws-security-monitoring-sink"
    bus           = "aws-security-monitoring-bus"
    alerts_rule   = "aws-security-monitoring-alerts-rule"
    alerts_topic  = "aws-security-monitoring-alerts-sns"
    console_role  = "aws-security-monitoring-console-role"
    console_rule  = "aws-security-monitoring-console-rule"
    console_topic = "aws-security-monitoring-console-sns"
    github_key    = "alias/aws-security-monitoring-github-kms"
    # The role the console may assume in a client with the SIEM (docs/siem.md).
    siem_search_role = "aws-security-jumpstart-siem-search-role"
    # The one it opens pull requests with, through a client's own GitHub access app.
    pull_request_role = "aws-mgmt-github-access-partner-role"
    # The roles the reader role may assume in every client account.
    client_roles = ["aws-org-jumpstart-monitor-role", "aws-mgmt-jumpstart-monitor-role"]
    # The workflow that writes the pages (aws-alert-emails).
    email_workflow = {
      workflow      = "aws-security-monitoring-alerts-sfn"
      workflow_role = "aws-security-monitoring-alerts-sfn-role"
      start_role    = "aws-security-monitoring-alerts-start-role"
    }
  }
  # Event patterns per monitoring.forward key.
  monitoring_events = {
    alarms    = { source = "aws.cloudwatch", detail_type = "CloudWatch Alarm State Change" }
    guardduty = { source = "aws.guardduty", detail_type = "GuardDuty Finding" }
    health    = { source = "aws.health", detail_type = "AWS Health Event" }
    # The SIEM's own alerts, always forwarded when it is on.
    siem = { source = "jumpstart.siem", detail_type = "Jumpstart SIEM Alert" }
    # A root sign-in to the management account, always forwarded unless the SIEM
    # is on, which reports it itself.
    root = { source = "aws.signin", detail_type = "AWS Console Sign In via CloudTrail" }
  }
  monitoring_forward_keys = [for k in keys(local.monitoring_events) : k if !contains(["siem", "root"], k)]
  monitoring_share_types  = ["AWS::CloudWatch::Metric", "AWS::Logs::LogGroup", "AWS::XRay::Trace", "AWS::ApplicationInsights::Application", "AWS::InternetMonitor::Monitor"]

  monitoring = local.monitoring_in.enabled ? {
    role              = "aws-org-jumpstart-monitor-role"
    mgmt_role         = "aws-mgmt-jumpstart-monitor-role"
    events_role       = "aws-org-jumpstart-events-role"
    rule              = "aws-org-jumpstart-alerts-rule"
    mgmt_events_role  = "aws-mgmt-jumpstart-events-role"
    mgmt_rule         = "aws-mgmt-jumpstart-alerts-rule"
    stackset          = "aws-org-jumpstart-monitoring-stackset"
    external_id       = tostring(local.monitoring_in.external_id)
    hub_account_id    = tostring(local.monitoring_in.jumpstart_account_id)
    trusted_principal = "arn:aws:iam::${local.monitoring_in.jumpstart_account_id}:role/${local.monitoring_hub_names.reader_role}"
    # The console's own role, which staff can't use. For what only Jumpstart's app does.
    console_principal = "arn:aws:iam::${local.monitoring_in.jumpstart_account_id}:role/${local.monitoring_hub_names.console_role}"
    sink_arn          = try(tostring(local.monitoring_in.sink_arn), null)
    # The sink for each region.
    sinks = merge(
      { for r, a in try(local.monitoring_in.sink_arns, {}) : r => tostring(a) if r != local.client.regions.primary },
      local.monitoring_in.sink_arn == null ? {} : { (local.client.regions.primary) = tostring(local.monitoring_in.sink_arn) },
    )
    primary_region = local.client.regions.primary
    # Alerts are forwarded from every allowed region. IAM roles are global.
    regions       = sort(distinct(concat([local.client.regions.primary], local.client.regions.allowed)))
    share         = sort(distinct(local.monitoring_in.share))
    event_bus_arn = try(tostring(local.monitoring_in.event_bus_arn), null)
    forward       = local.monitoring_in.event_bus_arn == null ? {} : { for k in distinct(concat(local.monitoring_in.forward, local.siem_on ? ["siem"] : [])) : k => local.monitoring_events[k] if contains(keys(local.monitoring_events), k) }
    read_logs     = local.monitoring_in.read_logs
  } : null

  # Where a root sign-in is recorded, whatever region the account uses: AWS picks
  # one of these three.
  root_signin_emails = try(sort(distinct([for e in local.root_signin_alert.emails : lower(tostring(e))])), [])
  root_signin = local.root_signin_alert.enabled != true ? null : {
    regions        = ["us-east-1", "us-east-2", "us-west-2"]
    primary_region = local.client.regions.primary
    # null: the management account's root address.
    emails        = local.root_signin_alert.emails == null ? null : local.root_signin_emails
    rule          = "aws-mgmt-root-signin-rule"
    topic         = "aws-mgmt-root-signin-sns"
    role          = "aws-mgmt-root-signin-role"
    source        = local.monitoring_events.root.source
    event_bus_arn = local.siem_on || !local.monitoring_in.enabled ? null : try(tostring(local.monitoring_in.event_bus_arn), null)
    # The workflow that writes the email (aws-alert-emails).
    email_workflow = {
      workflow      = "aws-mgmt-root-signin-sfn"
      workflow_role = "aws-mgmt-root-signin-sfn-role"
      start_role    = "aws-mgmt-root-signin-start-role"
    }
  }

  monitoring_alert_emails = local.monitoring_hub_in.enabled ? sort(distinct([for e in local.monitoring_hub_in.alert_emails : lower(tostring(e))])) : []
  monitoring_hub_regions  = sort(distinct(length(local.monitoring_hub_in.regions) == 0 ? [local.client.regions.primary] : local.monitoring_hub_in.regions))
  monitoring_hub = local.monitoring_hub_in.enabled ? merge(local.monitoring_hub_names, {
    account = local.monitoring_hub_in.account
    # A sink per region; everything else in the primary one.
    regions        = local.monitoring_hub_regions
    primary_region = local.client.regions.primary
    readers        = sort(distinct(local.monitoring_hub_in.readers))
    # Identity Center role names embed the permission set name.
    reader_permission_sets = sort(distinct([for ps in local.monitoring_hub_in.reader_permission_sets : lookup(local.technical_names, ps, ps)]))
    clients                = { for k, c in local.monitoring_hub_in.clients : k => { org_id = c.org_id, external_id = c.external_id } }
    alert_emails           = local.monitoring_alert_emails
    org_ids                = sort(distinct([for c in local.monitoring_hub_in.clients : c.org_id]))
    share                  = local.monitoring_share_types
    events                 = local.monitoring_events
    console = local.monitoring_console_in.enabled ? {
      issuer     = trimsuffix(tostring(local.monitoring_console_in.issuer), "/")
      audience   = tostring(local.monitoring_console_in.audience)
      ingest_url = try(tostring(local.monitoring_console_in.ingest_url), null)
      github_key = local.monitoring_console_in.github_app_key
    } : null
  }) : null
  monitoring_console_in = merge(local.d.monitoring_hub.console, try(local.c.monitoring_hub.console, {}))

  # 16 characters or more, from the ones AWS allows.
  monitoring_external_id_re = "^[A-Za-z0-9+=,.@:/-]{16,1000}$"
  bad_monitoring = concat(
    !local.monitoring_in.enabled ? [] : concat(
      can(regex("^[0-9]{12}$", tostring(local.monitoring_in.jumpstart_account_id))) ? [] : ["monitoring.jumpstart_account_id must be a 12-digit AWS account ID"],
      can(regex(local.monitoring_external_id_re, tostring(local.monitoring_in.external_id))) ? [] : ["monitoring.external_id must be 16 or more of letters, digits and +=,.@:/- (Jumpstart issues it)"],
      local.monitoring_in.sink_arn == null ? [] : (
        can(regex("^arn:aws:oam:${local.client.regions.primary}:${local.monitoring_in.jumpstart_account_id}:sink/[A-Za-z0-9-]+$", tostring(local.monitoring_in.sink_arn)))
        ? [] : ["monitoring.sink_arn must be an OAM sink in monitoring.jumpstart_account_id and in client.regions.primary (${local.client.regions.primary}): links only reach a sink in their own region"]
      ),
      local.monitoring_in.event_bus_arn == null ? [] : (
        can(regex("^arn:aws:events:[a-z0-9-]+:${local.monitoring_in.jumpstart_account_id}:event-bus/[A-Za-z0-9._-]+$", tostring(local.monitoring_in.event_bus_arn)))
        ? [] : ["monitoring.event_bus_arn must be an event bus in monitoring.jumpstart_account_id"]
      ),
      [for t in local.monitoring_in.share : "monitoring.share: unknown type ${t}; use ${join(", ", local.monitoring_share_types)}" if !contains(local.monitoring_share_types, t)],
      [for k in local.monitoring_in.forward : "monitoring.forward: unknown ${k}; use ${join(", ", local.monitoring_forward_keys)}" if !contains(local.monitoring_forward_keys, k)],
      contains([true, false], local.monitoring_in.read_logs) ? [] : ["monitoring.read_logs must be true or false"],
      [for r, a in try(local.monitoring_in.sink_arns, {}) : "monitoring.sink_arns.${r}: ${r} is not in client.regions.allowed" if !contains(local.client.regions.allowed, r)],
      [
        for r, a in try(local.monitoring_in.sink_arns, {}) : "monitoring.sink_arns.${r} must be an OAM sink in monitoring.jumpstart_account_id and in ${r}"
        if !can(regex("^arn:aws:oam:${r}:${local.monitoring_in.jumpstart_account_id}:sink/[A-Za-z0-9-]+$", tostring(a)))
      ],
    ),
    !local.monitoring_hub_in.enabled ? [] : concat(
      contains(keys(local.accounts), coalesce(try(tostring(local.monitoring_hub_in.account), null), "-"))
      ? [] : ["monitoring_hub.account must be a key under aws.accounts"],
      length(local.monitoring_hub_in.readers) + length(local.monitoring_hub_in.reader_permission_sets) > 0 ? [] : ["monitoring_hub needs reader_permission_sets or readers, or nobody can use the reader role"],
      [for r in local.monitoring_hub_in.readers : "monitoring_hub.readers: ${r} must be an IAM role ARN (wildcards allowed after role/), never an account root" if !can(regex("^arn:aws:iam::[0-9]{12}:role/.+$", r))],
      [for ps in local.monitoring_hub_in.reader_permission_sets : "monitoring_hub.reader_permission_sets: ${ps} is not a permission set this config makes" if !contains(keys(local.permission_sets), lookup(local.technical_names, ps, ps))],
      [for e in local.monitoring_alert_emails : "monitoring_hub.alert_emails: ${e} is not an email address" if !can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))],
      [for r in local.monitoring_hub_regions : "monitoring_hub.regions: ${r} must be in client.regions.allowed, or the region guardrail blocks the sink" if !contains(local.client.regions.allowed, r)],
      !local.monitoring_console_in.enabled ? [] : concat(
        can(regex("^https://[a-z0-9.-]+(/[A-Za-z0-9._/-]*)?$", try(tostring(local.monitoring_console_in.issuer), ""))) ? [] : ["monitoring_hub.console.issuer must be an https URL, like https://console.example.com/api/public/oidc"],
        try(local.monitoring_console_in.ingest_url, null) == null || can(regex("^https://", try(tostring(local.monitoring_console_in.ingest_url), ""))) ? [] : ["monitoring_hub.console.ingest_url must be an https URL"],
        can(regex("^[0-9]{1,3}$", tostring(local.monitoring_console_in.github_app_key))) ? [] : ["monitoring_hub.console.github_app_key must be a number: 0 for none, 1 for the first key"],
      ),
      flatten([for k, c in local.monitoring_hub_in.clients : concat(
        can(regex("^o-[a-z0-9]{10,32}$", try(c.org_id, ""))) ? [] : ["monitoring_hub.clients.${k}: org_id must look like o-abcd123456"],
        can(regex(local.monitoring_external_id_re, try(c.external_id, ""))) ? [] : ["monitoring_hub.clients.${k}: external_id must be 16 or more of letters, digits and +=,.@:/-"],
      )]),
      [
        for id in distinct([for c in local.monitoring_hub_in.clients : try(c.external_id, "")]) : "monitoring_hub.clients: external_id ${id} is used by more than one client; each client needs its own"
        if length([for c in local.monitoring_hub_in.clients : c if try(c.external_id, "") == id]) > 1
      ],
    ),
  )

  # ---- Google groups ---------------------------------------------------------
  # team-* groups say who someone is; access groups say what they get.

  # Everyone with each Cloudflare role, through a team or an active grant.
  cf_members = { for role in keys(local.cloudflare.roles) : role => sort(distinct(concat(
    [
      for e, p in local.active_people : e
      if anytrue([for t in p.teams : try(local.access[t].cloudflare, null) == role])
    ],
    [
      for g in local.active_grants : g.person
      if g.system == "cloudflare" && g.role == role && contains(keys(local.active_people), g.person)
    ],
  ))) }

  google_groups = merge(
    { for team in keys(local.access) : "team-${team}" => {
      kind        = "people"
      description = "Everyone in ${team} (managed by Jumpstart)"
      members     = sort([for e, p in local.active_people : e if contains(p.teams, team)])
    } },
    { for name, g in local.groups : name => {
      kind        = "access"
      description = g.description
      members     = g.members
    } },
    { for role, members in local.cf_members : "cf-shared-${role}" => {
      kind        = "access"
      description = "Cloudflare ${role} (managed by Jumpstart)"
      members     = members
    } },
  )

  # Google admin roles, from teams and active grants, keyed "<role>/<email>".
  google_admin_pairs = distinct(concat(
    flatten([
      for e, p in local.active_people : [
        for t in p.teams : [for r in try(local.access[t].google, []) : { role = tostring(r), email = e }]
      ]
    ]),
    [
      for g in local.active_grants : { role = g.role, email = g.person }
      if g.system == "google" && contains(keys(local.active_people), g.person)
    ],
  ))

  google = {
    existing     = local.existing_setup
    domain       = local.client.domain
    schema_name  = "jumpstart"
    github_field = local.identity.github_username_attribute
    users = { for p in local.people : p.email => {
      given_name  = p.given_name
      family_name = p.family_name
      github      = p.github
      suspended   = p.status != "active"
    } }
    groups = { for name, g in local.google_groups : name => merge(g, {
      email = "${name}@${local.client.domain}"
      # A group that receives alerts accepts AWS's mail.
      external_mail = contains(concat(local.monitoring_alert_emails, local.root_signin_emails), "${name}@${local.client.domain}")
    }) }
    admin_roles = local.identity.admin_roles
    admin_assignments = { for x in local.google_admin_pairs : "${x.role}/${x.email}" => {
      role      = x.role
      role_name = local.identity.admin_roles[x.role]
      email     = x.email
    } if contains(keys(local.identity.admin_roles), x.role) }
  }

  # ---- GitHub ------------------------------------------------------------------
  # A team-<team> for every team with a github permission. People without a
  # GitHub username are left out.

  github_roles      = ["read", "triage", "write", "maintain", "admin"]
  github_permission = { read = "pull", triage = "triage", write = "push", maintain = "maintain", admin = "admin" }

  github_teams = { for t, a in local.access : "team-${t}" => {
    team        = t
    permission  = tostring(a.github)
    description = "Everyone in ${t} (managed by Jumpstart)"
    members     = sort([for e, p in local.active_people : p.github if contains(p.teams, t) && p.github != null])
  } if try(a.github, null) != null }

  github_grants = [
    for g in local.active_grants : merge(g, { login = local.active_people[g.person].github })
    if g.system == "github" && contains(keys(local.active_people), g.person) && try(local.active_people[g.person].github, null) != null
  ]
  github_owners = sort(distinct(concat(
    flatten([for t in local.github.owners : [for e, p in local.active_people : p.github if contains(p.teams, t) && p.github != null]]),
    [for g in local.github_grants : g.login if g.scope == "org" && g.role == "owner"],
  )))
  github_members = sort(distinct(concat(
    flatten([for t in values(local.github_teams) : t.members]),
    [for g in local.github_grants : g.login],
    local.github_owners,
  )))

  # Grants on one repo, or on every managed repo with scope org.
  github_repo_grants = { for name in keys(local.github.repos) : name => [
    for g in local.github_grants : g if g.role != "owner" && (g.scope == name || g.scope == "org")
  ] }
  # The repo each service's code, deploy workflow and GitHub environments live in.
  service_repo = { for name, s in local.deployed : name => s.repo }
  # The repos that make releases, where the release app is installed: a service
  # there deploys from release tags, or every merge is a release.
  releasing_repos = [for name, r in local.github.repos : name if try(r.auto_release, false) || anytrue([
    for s in values(local.deployed) : s.repo == name && anytrue([for e in s.envs : contains(local.release_envs, e)])
  ])]

  # The app that makes release tags. The GitHub access app is on every repo where
  # one deploys something, a release app of the client's own on the first kind.
  release_app_id    = local.github.release_app_id != null ? tonumber(local.github.release_app_id) : var.release_app_id
  release_app_repos = local.github.release_app_id != null ? local.releasing_repos : local.tag_deploy_repos

  # The repos where a release tag deploys something.
  tag_deploy_repos = distinct(concat(local.releasing_repos, length(local.release_envs) > 0 && try(local.ci_settings.repo, null) != null ? [local.ci_settings.repo] : []))

  # Each GitHub environment's variables: the account and region it works in.
  region_variables = { AWS_REGION = local.client.regions.primary }
  mgmt_account     = one([for k, a in local.accounts : k if a.scope == "mgmt"])
  # A repo with a Cloudflare app also gets the Cloudflare account.
  cf_variables = { for name in keys(local.github.repos) : name => {
    for k, v in { CLOUDFLARE_ACCOUNT_ID = try(local.cloudflare.account_id, null) } : k => v
    if v != null && anytrue([for n in keys(local.cf_apps_in) : local.service_repo[n] == name])
  } }
  infra_environment = {
    variables         = local.region_variables
    account_variables = { AWS_ACCOUNT_ID = local.mgmt_account }
  }
  # GitHub environments per repo. On the infra repo: infra, and infra-<env> for
  # each environment that deploys from release tags, and access, for the jobs
  # that open access pull requests. On a service's repo: each
  # environment it deploys to. Where a tag releases something: release, for the
  # job that makes it. Each accepts main only, or release tags only. None on
  # GitHub Free's private repos.
  github_environments = { for name, r in local.github.repos : name => (
    local.github.plan == "free" && try(r.visibility, "private") != "public" ? {} : merge(
      name == try(local.ci_settings.repo, null) ? merge(
        { (local.ci_settings.environment) = merge(local.infra_environment, { branches = ["main"], tags = [] }) },
        { for e, ge in local.ci.release_environments : ge => merge(local.infra_environment, { branches = [], tags = local.github.tag_ruleset.patterns }) },
        { access = { branches = ["main"], tags = [], variables = {}, account_variables = {} } },
      ) : {},
      contains(local.tag_deploy_repos, name) ? { (local.releases_in.environment) = { branches = ["main"], tags = [], variables = {}, account_variables = {} } } : {},
      { for env in distinct(flatten([for s in values(local.deployed) : s.envs if s.repo == name])) : env => (
        local.deploys_from[env] == "release"
        ? {
          branches  = []
          tags      = local.github.tag_ruleset.patterns
          variables = tomap(merge(local.region_variables, local.cf_variables[name], local.release_source == null ? {} : { SOURCE_ENVIRONMENT = local.release_source }))
          account_variables = tomap(merge({ AWS_ACCOUNT_ID = "${env}-workloads" },
          local.release_source == null ? {} : { SOURCE_AWS_ACCOUNT_ID = "${local.release_source}-workloads" }))
        }
        : {
          branches          = ["main"]
          tags              = []
          variables         = tomap(merge(local.region_variables, local.cf_variables[name]))
          account_variables = tomap({ AWS_ACCOUNT_ID = "${env}-workloads" })
        }
      ) },
    )
  ) }

  # The client's own machines get only a run's first attempt.
  repo_runner_variables = { for name, r in local.github.repos : name => { for k, labels in {
    JUMPSTART_RUNNERS_FIRST_TRY = try(r.visibility, "private") == "public" || length(local.runner_labels_onprem) == 0 ? {} : local.runner_labels
    JUMPSTART_RUNNERS           = local.runner_labels_public
  } : k => jsonencode(labels) if length(labels) > 0 } }

  github_repos = { for name, r in local.github.repos : name => {
    # null, only with existing_setup: as it is on GitHub.
    visibility  = try(r.visibility, local.existing_setup ? null : "private")
    description = try(r.description, local.existing_setup ? null : "")
    topics      = try(tolist(r.topics), local.existing_setup ? null : [])
    # Each service's deploy workflow reports "<service> ready" on every pull
    # request.
    required_checks = distinct(concat(
      local.github.default_branch_ruleset.required_checks,
      try(tolist(r.required_checks), []),
      name == try(local.ci_settings.repo, null) ? local.ci_settings.required_checks : [],
      [for n in sort(keys(local.deployed)) : "${n} ready" if local.service_repo[n] == name],
    ))
    environments = local.github_environments[name]
    # Who can create its release tags: anyone who can push, the apps in
    # tag_app_ids, or organization owners.
    tag_creation = (
      !coalesce(local.github.tag_ruleset.restrict_creation, local.release_app_id != null || (local.strict && contains(local.tag_deploy_repos, name))) ? "anyone"
      : local.release_app_id != null || length(local.github.tag_ruleset.bypass_app_ids) > 0 ? "apps"
      : "owners"
    )
    # The apps that may create, move and delete its release tags. GitHub accepts
    # only apps that are installed on the repo.
    tag_app_ids = distinct(concat(
      [for id in local.github.tag_ruleset.bypass_app_ids : tonumber(id)],
      local.release_app_id != null && contains(local.release_app_repos, name) ? [local.release_app_id] : [],
    ))
    # Repository variables, for jobs outside any environment.
    variables = merge(
      name == try(local.ci_settings.repo, null) ? local.region_variables : {},
      local.repo_runner_variables[name],
    )
    account_variables = name == try(local.ci_settings.repo, null) ? merge(
      { AWS_MGMT_ACCOUNT_ID = local.mgmt_account },
      local.evidence == null ? {} : { (local.evidence.account_variable) = local.evidence.account },
    ) : {}
    # A repo's own teams win over the access matrix; "none" drops the team.
    teams = {
      for slug, t in local.github_teams : slug => local.github_permission[try(r.teams[t.team], t.permission)]
      if try(r.teams[t.team], t.permission) != "none" && contains(local.github_roles, try(r.teams[t.team], t.permission))
    }
    # The highest permission any active grant gives each person.
    users = { for login in distinct([for g in local.github_repo_grants[name] : g.login]) : login => local.github_permission[
      local.github_roles[max([for g in local.github_repo_grants[name] : index(local.github_roles, g.role) if g.login == login]...)]
    ] }
  } }

  github_out = merge(local.github, {
    existing      = local.existing_setup
    billing_email = replace(local.github.billing_email, "{domain}", local.client.domain)
    # Whether anyone with write access can release: tag creation is unlocked, or
    # it is a private repo on GitHub Free, which has no rules there.
    release_tags_unguarded = length(local.release_envs) > 0 && anytrue([
      for name, r in local.github_repos : r.tag_creation == "anyone" || (local.github.plan == "free" && r.visibility != "public")
      if contains(local.tag_deploy_repos, name)
    ])
    # With SOC 2 enforced, the org must require two-factor authentication.
    soc2_enforced = local.soc2_mode == "enforced"
    teams = { for slug, t in local.github_teams : slug => merge(t, {
      permission = lookup(local.github_permission, t.permission, t.permission)
    }) }
    # login -> admin (organization owner) or member
    members = { for l in local.github_members : l => contains(local.github_owners, l) ? "admin" : "member" }
    repos   = local.github_repos
  })

  # ---- Cloudflare --------------------------------------------------------------
  # Each role is a Google group (cf-shared-<role>) and an Access group of the
  # same name. Dashboard roles are given to each person.

  cf_super_admins = [for e in try(local.cloudflare.super_admins, []) : lower(e)]
  cf_dashboard = { for e in sort(distinct(flatten([
    for role, members in local.cf_members : members if length(try(local.cloudflare.roles[role].account_roles, [])) > 0
    ]))) : e => sort(distinct(flatten([
    for role, members in local.cf_members : try(local.cloudflare.roles[role].account_roles, []) if contains(members, e)
  ]))) if !contains(local.cf_super_admins, e) }

  cf_sign_in = (
    local.cloudflare.google_saml != null ? "saml"
    : local.cloudflare.google_idp_client_id != null ? "oauth" : null
  )
  # The Google groups the SAML app must send.
  cf_saml_groups = sort(concat(
    [for role in keys(local.cloudflare.roles) : "cf-shared-${role}"],
    [for team in keys(local.access) : "team-${team}"],
  ))

  cloudflare_out = merge(local.cloudflare, {
    existing = local.existing_setup
    # How people sign in: saml, oauth, or null when not set up yet.
    sign_in = local.cf_sign_in
    # What to enter in the Google SAML app. Null until cloudflare.team is set.
    saml_app = local.cloudflare.team == null ? null : {
      acs_url   = "https://${local.cloudflare.team}.cloudflareaccess.com/cdn-cgi/access/callback"
      entity_id = "https://${local.cloudflare.team}.cloudflareaccess.com/cdn-cgi/access/callback"
      name_id   = "Basic Information > Primary email (format EMAIL)"
      groups    = local.cf_saml_groups
    }
    groups = { for role in keys(local.cloudflare.roles) : "cf-shared-${role}" => {
      role  = role
      email = "cf-shared-${role}@${local.client.domain}"
    } }
    # email -> account role names
    members = local.cf_dashboard
    apps = { for name, a in local.cloudflare.access_apps : name => {
      host    = a.host
      allow   = [for r in a.allow : "cf-shared-${r}"]
      session = try(a.session, "24h")
    } }
    # Access groups for the teams a tunnel app or a site allows.
    team_groups = { for team in local.access_teams : "team-${team}" => {
      team  = team
      email = "team-${team}@${local.client.domain}"
    } }
    # The zone's rate limits for external tunnel apps, and whether the
    # Cloudflare Managed Ruleset runs (Pro and up).
    rate_limits = local.rate_limits
    managed_waf = local.cloudflare.plan != "free" && length(local.external_apps) > 0
    # Everyone in people may open the access portal.
    portal = local.cloudflare.access_portal.host == null ? null : {
      host    = local.cloudflare.access_portal.host
      session = try(local.cloudflare.access_portal.session, "24h")
      allow   = [for team in keys(local.access) : "team-${team}@${local.client.domain}"]
      # The same groups by name, for SAML.
      allow_groups = [for team in keys(local.access) : "team-${team}"]
    }
  })

  # ---- Static sites ----------------------------------------------------------------
  # Each site is a Cloudflare Pages project, served at
  # <prefix>-<site>.pages.dev.

  sites_in = merge(local.d.sites, try(local.c.sites, {}))
  sites = { for name, s in local.sites_in : name => {
    project       = "${local.prefix}-${name}"
    owner         = try(local.github.org, null)
    repo          = try(s.repo, local.ci_settings.repo)
    deploys_from  = try(s.deploys_from, local.gp_site.deploys_from)
    branch        = try(s.branch, local.gp_site.branch)
    build_command = try(s.build_command, local.gp_site.build_command)
    output_dir    = try(s.output_dir, local.gp_site.output_dir)
    root_dir      = try(s.root_dir, local.gp_site.root_dir)
    previews      = try(s.previews, local.gp_site.previews)
    host          = try(s.host, null)
    # What the client asked for; access below is what is applied.
    protect = try(s.protect, local.gp_site.protect)
    allow   = [for r in try(tolist(s.allow), tolist(local.gp_site.allow)) : tostring(r)]
    teams   = [for t in try(tolist(s.teams), tolist(local.gp_site.teams)) : tostring(t)]
    session = try(s.session, local.gp_site.session)
  } }
  # Sign-in needs Zero Trust and Google sign-in. Until then previews are
  # public.
  cf_access_on = local.cloudflare.zero_trust && local.cf_sign_in != null
  sites_out = { for name, s in local.sites : name => merge(
    { for k, v in s : k => v if !contains(["protect", "allow", "teams", "session"], k) },
    {
      access = !local.cf_access_on || s.protect == "none" ? null : {
        protect = s.protect
        app     = "cf-shared-site-${name}-app"
        policy  = "cf-shared-site-${name}-policy"
        # Naming neither roles nor teams lets every Cloudflare role in.
        allow = concat(
          [for r in(length(s.allow) + length(s.teams) > 0 ? s.allow : keys(local.cloudflare.roles)) : "cf-shared-${r}"],
          [for t in s.teams : "team-${t}"],
        )
        session = s.session
      }
    },
  ) }

  # ---- Cloudflare apps -------------------------------------------------------------
  # A web app and its API as a Cloudflare Worker, with a D1 database, in every
  # environment, keyed "<env>/<name>" (docs/cloudflare-apps.md).

  cf_apps_raw = merge(concat([{}], [
    for name, s in local.cf_apps_in : {
      for env in try(s.envs, local.env_names) : "${env}/${name}" => merge(
        local.gp_cf,
        { for k, v in s : k => v if !contains(["env_overrides", "envs", "host"], k) },
        # host is the address without an environment in it, so prod's.
        local.env_subdomain[env] == "" && can(s.host) ? { host = s.host } : {},
        try(s.env_overrides[env], {}),
        { name = name, env = env },
      ) if contains(local.env_names, env)
    }
  ])...)
  cf_apps = { for k, a in local.cf_apps_raw : k => {
    name          = a.name
    env           = a.env
    protected     = contains(local.protected_envs, a.env)
    worker        = "cf-${a.env}-${a.name}-worker"
    database      = a.database == true
    database_name = "cf-${a.env}-${a.name}-d1"
    location      = a.location
    jurisdiction  = a.jurisdiction
    health_check  = a.health_check
    host = try(tostring(a.host), join(".", compact([
      a.name, local.env_subdomain[a.env], local.client.domain,
    ])))
    teams = [for t in try(tolist(a.teams), []) : tostring(t)]
    # Who signs in with Google first. null: the app is public.
    access = !local.cf_access_on || local.cf_exposure[k] != "internal" ? null : {
      app     = "cf-${a.env}-${a.name}-app"
      policy  = "cf-${a.env}-${a.name}-policy"
      session = a.session
      # Naming neither roles nor teams lets every Cloudflare role in.
      allow = concat(
        [for r in(length(a.allow) + length(a.teams) > 0 ? a.allow : keys(local.cloudflare.roles)) : "cf-shared-${r}"],
        [for t in a.teams : "team-${t}"],
      )
    }
  } }
  # Unless it is set, a protected environment is public, and the others ask for
  # a sign-in once Google sign-in is set up.
  cf_exposure = { for k, a in local.cf_apps_raw : k => (
    a.exposure != null ? a.exposure : !contains(local.protected_envs, a.env) && local.cf_access_on ? "internal" : "external"
  ) }

  # ---- Tunnels -------------------------------------------------------------------
  # Apps on the client's own machines, through Cloudflare Tunnels
  # (docs/tunnels.md).

  gp_tunnel  = merge(local.d.golden_paths.tunnel_service, try(local.c.golden_paths.tunnel_service, {}))
  tunnels_in = merge(local.d.tunnels, try(local.c.tunnels, {}))
  tunnels = { for name, t in local.tunnels_in : name => {
    name      = "${local.prefix}-${name}"
    replicas  = try(tonumber(t.replicas), 1)
    connected = try(t.connected, false) == true
  } }

  # With on-prem runners, the Orchard controller is an internal app for ops and
  # admin.
  orchard_tunnel = (local.runners_onprem && local.runners_in.onprem.orchard_url != null
    ? try(coalesce(local.runners_in.onprem.tunnel, length(local.tunnels_in) == 1 ? one(keys(local.tunnels_in)) : null), null)
  : null)
  orchard_service = local.orchard_tunnel == null ? {} : {
    orchard = {
      type               = "tunnel"
      tunnel             = local.orchard_tunnel
      origin             = local.runners_in.onprem.orchard_url
      exposure           = "internal"
      allow              = []
      teams              = [for t in ["ops", "admin"] : t if contains(keys(local.access), t)]
      origin_server_name = "orchard-controller"
      origin_ca          = "orchard.crt"
    }
  }

  # Durations a rate limit may use, in seconds.
  durations = { "10s" = 10, "1m" = 60, "2m" = 120, "5m" = 300, "10m" = 600, "1h" = 3600, "1d" = 86400 }
  # What each Cloudflare plan allows for rate limiting rules.
  rate_limit_plans = {
    free     = { rules = 1, by_host = false, periods = [10], timeouts = [10] }
    pro      = { rules = 2, by_host = true, periods = [10, 60], timeouts = [10, 60, 120, 300, 600, 3600] }
    business = { rules = 5, by_host = true, periods = [10, 60, 120, 300, 600], timeouts = [10, 60, 120, 300, 600, 3600, 86400] }
  }
  rl_plan = try(local.rate_limit_plans[local.cloudflare.plan], local.rate_limit_plans.free)

  ts_exposure = { for name, s in local.tunnel_services_in : name => try(tostring(s.exposure), local.gp_tunnel.exposure) }
  ts_rate     = { for name, s in local.tunnel_services_in : name => merge(local.gp_tunnel.rate_limit, try(s.rate_limit, {})) }

  tunnel_services = { for name, s in local.tunnel_services_in : name => {
    tunnel      = try(tostring(s.tunnel), null)
    tunnel_name = try(local.tunnels[tostring(s.tunnel)].name, null)
    origin      = try(tostring(s.origin), null)
    host        = try(tostring(s.host), "${name}.${local.client.domain}")
    exposure    = local.ts_exposure[name]
    internal    = local.ts_exposure[name] != "external"
    enabled     = try(s.enabled, local.gp_tunnel.enabled) == true
    session     = try(tostring(s.session), local.gp_tunnel.session)
    # The Access groups that may open the app.
    access_groups = local.ts_exposure[name] == "external" ? [] : concat(
      [for r in try(tolist(s.allow), local.gp_tunnel.allow) : "cf-shared-${r}"],
      [for t in try(tolist(s.teams), local.gp_tunnel.teams) : "team-${t}"],
    )
    origin_server_name = try(tostring(s.origin_server_name), local.gp_tunnel.origin_server_name)
    ca_pool            = try(s.origin_ca, local.gp_tunnel.origin_ca) == null ? null : "/etc/cloudflared/ca/${try(s.origin_ca, local.gp_tunnel.origin_ca)}"
    rate_limit = local.ts_exposure[name] != "external" ? null : {
      requests = try(tonumber(local.ts_rate[name].requests), 0)
      period   = try(local.durations[tostring(local.ts_rate[name].period)], tonumber(local.ts_rate[name].period), 0)
      timeout  = try(local.durations[tostring(local.ts_rate[name].timeout)], tonumber(local.ts_rate[name].timeout), 0)
    }
    app_name    = "cf-shared-${name}-app"
    policy_name = "cf-shared-${name}-policy"
  } }

  # The zone's rate limits. Pro and Business have a rule per external app; when
  # there are more apps than rules, the last rule covers the rest with the
  # tightest limit. Free has one rule for the whole zone, with the tightest
  # limit of all.
  external_apps = sort([for n, t in local.tunnel_services : n if t.enabled && !t.internal])
  rl_own        = length(local.external_apps) <= local.rl_plan.rules ? local.external_apps : slice(local.external_apps, 0, local.rl_plan.rules - 1)
  rl_shared     = [for n in local.external_apps : n if !contains(local.rl_own, n)]
  # The tightest limit of a group: fewest requests a second.
  rl_tightest = { for k, g in { all = local.external_apps, shared = local.rl_shared } : k => (length(g) == 0 ? null : split("|", sort([
    for n in g : format("%020.6f|%s", local.tunnel_services[n].rate_limit.requests / max(local.tunnel_services[n].rate_limit.period, 1), n)
  ])[0])[1]) }
  rate_limits = length(local.external_apps) == 0 ? [] : (!local.rl_plan.by_host ? [{
    ref         = "jumpstart-tunnel-apps"
    description = "Tunnel apps ${join(", ", local.external_apps)}: zone-wide, Free plans match on path only"
    expression  = "(http.request.uri.path contains \"/\")"
    requests    = local.tunnel_services[local.rl_tightest.all].rate_limit.requests
    period      = local.tunnel_services[local.rl_tightest.all].rate_limit.period
    timeout     = local.tunnel_services[local.rl_tightest.all].rate_limit.timeout
    }] : concat([for n in local.rl_own : {
      ref         = "jumpstart-tunnel-${n}"
      description = "Tunnel app ${n}"
      expression  = "(http.host eq \"${local.tunnel_services[n].host}\")"
      requests    = local.tunnel_services[n].rate_limit.requests
      period      = local.tunnel_services[n].rate_limit.period
      timeout     = local.tunnel_services[n].rate_limit.timeout
      }], length(local.rl_shared) == 0 ? [] : [{
      ref         = "jumpstart-tunnel-shared"
      description = "Tunnel apps ${join(", ", local.rl_shared)}: share one rule, the plan's last"
      expression  = "(http.host in {${join(" ", [for n in local.rl_shared : "\"${local.tunnel_services[n].host}\""])}})"
      requests    = local.tunnel_services[local.rl_tightest.shared].rate_limit.requests
      period      = local.tunnel_services[local.rl_tightest.shared].rate_limit.period
      timeout     = local.tunnel_services[local.rl_tightest.shared].rate_limit.timeout
  }]))

  # Teams whose Access group (team-<team>) a tunnel app or a protected site allows.
  access_teams = sort(distinct(flatten(concat(
    [for n, t in local.tunnel_services : [for g in t.access_groups : trimprefix(g, "team-") if startswith(g, "team-")]],
    [for n, s in local.sites : s.teams if local.cf_access_on && s.protect != "none"],
    [for k, a in local.cf_apps : a.teams if a.access != null],
  ))))
  # Who a tunnel's health alert emails: ops and admin.
  tunnel_alert_emails = [for t in ["ops", "admin"] : "team-${t}@${local.client.domain}" if contains(keys(local.access), t)]

  # ---- Access policy -------------------------------------------------------------
  # What can be granted, who approves it and for how long. The first rule that
  # matches wins.

  access_policy = [for i, r in try(local.c.access_policy, concat(try(local.tight.access_policy, []), local.d.access_policy)) : {
    index     = i
    system    = tostring(r.system)
    scope     = tostring(r.scope)
    role      = tostring(r.role)
    approvers = [for t in try(tolist(r.approvers), []) : tostring(t)]
    approvals = try(tonumber(r.approvals), 1)
    max_days  = try(tonumber(r.max_days), 0)
  }]

  # Every system/scope/role a grant can name.
  grant_targets = {
    aws = flatten([
      for s in local.scopes : [for r in keys(local.aws_settings.roles) : "${s}/${r}"]
      if length(local.scope_accounts[s]) > 0
    ])
    github = concat(
      flatten([for repo in concat(keys(local.github.repos), ["org"]) : [for r in local.github_roles : "${repo}/${r}"]]),
      ["org/owner"],
    )
    cloudflare = [for r in keys(local.cloudflare.roles) : "shared/${r}"]
    google     = [for r in keys(local.identity.admin_roles) : "org/${r}"]
  }

  # "<system>/<scope>/<role>" -> index of the first matching rule, or null.
  rule_keys = distinct(concat(
    flatten([for sys, targets in local.grant_targets : [for t in targets : "${sys}/${t}"]]),
    [for g in local.grants : "${g.system}/${g.scope}/${g.role}"],
  ))
  rule_for = { for k in local.rule_keys : k => try([
    for r in local.access_policy : r.index
    if contains(["*", split("/", k)[0]], r.system)
    && contains(["*", split("/", k)[2]], r.role)
    && (r.scope == "*" || r.scope == split("/", k)[1]
    || (r.scope == "protected" && split("/", k)[0] == "aws" && contains(local.protected_envs, split("/", k)[1])))
  ][0], null) }

  # Everyone who could approve each grant: active people in the rule's approving
  # teams, the person getting access included. For a Jumpstart engineer,
  # jumpstart.engineer_approvers.
  grant_approvers = [for g in local.grants : try([
    for e, p in local.active_people : { email = e, login = p.github }
    if p.github != null && !p.jumpstart
    && length(setintersection(p.teams, contains(local.jumpstart_engineers, g.person) ? local.jumpstart.engineer_approvers
    : local.access_policy[local.rule_for["${g.system}/${g.scope}/${g.role}"]].approvers)) > 0
  ], [])]

  # The person getting access counts only when nobody else could approve it
  # (self_approval).
  access_grants = [for g in local.grants : merge(g, {
    active    = contains(local.active_grants, g)
    jumpstart = contains(local.jumpstart_engineers, g.person)
    rule      = local.rule_for["${g.system}/${g.scope}/${g.role}"]
    approvers = (contains(local.jumpstart_engineers, g.person) ? local.jumpstart.engineer_approvers
    : try(local.access_policy[local.rule_for["${g.system}/${g.scope}/${g.role}"]].approvers, []))
    approvals     = try(local.access_policy[local.rule_for["${g.system}/${g.scope}/${g.role}"]].approvals, 0)
    max_days      = try(local.access_policy[local.rule_for["${g.system}/${g.scope}/${g.role}"]].max_days, 0)
    self_approval = [for a in local.grant_approvers[g.index] : a.email] == [g.person]
    approver_logins = sort([
      for a in local.grant_approvers[g.index] : a.login if a.email != g.person || length(local.grant_approvers[g.index]) == 1
    ])
  })]

  access_catalog = flatten([for sys, targets in local.grant_targets : [
    for t in targets : {
      system    = sys
      scope     = split("/", t)[0]
      role      = split("/", t)[1]
      rule      = local.rule_for["${sys}/${t}"]
      approvers = local.access_policy[local.rule_for["${sys}/${t}"]].approvers
      approvals = local.access_policy[local.rule_for["${sys}/${t}"]].approvals
      max_days  = local.access_policy[local.rule_for["${sys}/${t}"]].max_days
    } if local.rule_for["${sys}/${t}"] != null
  ]])

  aws_user_emails = sort(distinct(concat(flatten([for g in values(local.groups) : g.members]), values(local.sandbox_owners))))
  aws_users       = { for e in local.aws_user_emails : e => local.active_people[e] }

  # ---- security services -------------------------------------------------------
  # GuardDuty for every account and allowed region, run from security-audit.

  guardduty_plans = {
    s3      = "S3_DATA_EVENTS"
    eks     = "EKS_AUDIT_LOGS"
    malware = "EBS_MALWARE_PROTECTION"
    rds     = "RDS_LOGIN_EVENTS"
    lambda  = "LAMBDA_NETWORK_LOGS"
    runtime = "RUNTIME_MONITORING"
  }
  security = {
    admin_account = contains(keys(local.accounts), "security-audit") ? "security-audit" : null
    guardduty = local.features.security.guardduty ? {
      regions = sort(distinct(concat([local.client.regions.primary], local.client.regions.allowed)))
      # Every plan is set explicitly, because AWS turns most on by default and
      # bills each.
      features          = { for k, api in local.guardduty_plans : api => contains(local.features.security.guardduty_protections, k) }
      finding_frequency = "FIFTEEN_MINUTES"
    } : null
  }

  # ---- validation inputs ---------------------------------------------------

  invalid_pairs = [
    for p in local.team_pairs : "${p.scope}/${p.role}"
    if !contains(local.pairs, { scope = p.scope, role = p.role })
  ]

  unknown_teams = distinct(flatten([
    for p in local.people : [for t in p.teams : "${p.email}: ${t}" if !contains(keys(local.access), t)]
  ]))

  standing_protected_access = [
    for p in local.team_pairs : "${p.team} has ${p.role} in ${p.scope}"
    if contains(local.protected_envs, p.scope) && p.role != "readonly" && !(p.role == "data" && contains(local.github.owners, p.team))
  ]

  # The management account controls every other one, so standing access there is
  # only what shows no file contents: its state bucket can hold secrets.
  org_admins = [for e, p in local.active_people : e if contains(p.teams, "org-admins")]
  standing_mgmt_access = !local.strict ? [] : [
    for p in local.team_pairs : "${p.team} has ${p.role}" if p.scope == "mgmt" && !contains(["view", "billing"], p.role)
  ]
  bad_root_signin_alert = concat(
    contains([true, false], local.root_signin_alert.enabled) ? [] : ["aws.root_signin_alert.enabled must be true or false"],
    local.root_signin_alert.emails == null || can(tolist(local.root_signin_alert.emails)) ? [] : ["aws.root_signin_alert.emails must be a list or null"],
    [for e in local.root_signin_emails : "aws.root_signin_alert.emails: ${e} is not an email address" if !can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", e))],
  )

  # Each grant needs a known person, a valid target, a ticket, and an expiry
  # its policy rule allows.
  people_emails = [for p in local.people : p.email]
  bad_grants = flatten([for g in local.access_grants : [
    for problem in concat(
      contains(keys(local.grant_targets), g.system) ? [] : ["system must be aws, github, cloudflare or google"],
      !contains(keys(local.grant_targets), g.system) || contains(lookup(local.grant_targets, g.system, []), "${g.scope}/${g.role}")
      ? [] : ["${g.system} has no scope/role ${g.scope}/${g.role} (see docs/access-requests.md)"],
      contains(local.people_emails, g.person) ? [] : ["not in people"],
      g.system != "github" || try([for p in local.people : p.github if p.email == g.person][0], null) != null
      ? [] : ["GitHub grants need the person's github username in people"],
      "${g.system}/${g.scope}/${g.role}" != "aws/mgmt/admin" || length(local.org_admins) == 0 || contains(local.org_admins, g.person)
      ? [] : ["only team org-admins can get admin on the management account"],
      g.ticket != "" ? [] : ["ticket is required"],
      can(formatdate("YYYY-MM-DD", "${g.expires}T00:00:00Z")) ? [] : ["expires must be a date, YYYY-MM-DD"],
      g.rule != null ? [] : ["no access_policy rule matches"],
      g.rule == null || !can(formatdate("YYYY-MM-DD", "${g.expires}T00:00:00Z"))
      || try(timecmp("${g.expires}T00:00:00Z", timeadd(plantimestamp(), "${g.max_days * 24}h")) <= 0, false)
      ? [] : ["expires is too far away; access_policy[${coalesce(g.rule, -1)}] allows ${g.max_days} day${g.max_days == 1 ? "" : "s"} from today"],
    ) : "grants[${g.index}] ${g.person} ${g.system}/${g.scope}/${g.role}: ${problem}"
  ]])

  bad_policy = flatten([for r in local.access_policy : [
    for problem in concat(
      contains(["*", "aws", "github", "cloudflare", "google"], r.system) ? [] : ["system must be *, aws, github, cloudflare or google"],
      length(r.approvers) > 0 ? [] : ["approvers is empty"],
      [for t in r.approvers : "approver ${t} is not a team under access" if !contains(keys(local.access), t)],
      r.max_days >= 1 ? [] : ["max_days must be 1 or more"],
      r.approvals >= 1 ? [] : ["approvals must be 1 or more"],
    ) : "access_policy[${r.index}]: ${problem}"
  ]])

  bad_access_matrix = concat(
    [for t, a in local.access : "${t}: github ${a.github} is not one of ${join(", ", local.github_roles)}" if try(a.github, null) != null && !contains(local.github_roles, try(tostring(a.github), "-"))],
    [for t, a in local.access : "${t}: cloudflare ${a.cloudflare} is not a key of cloudflare.roles" if try(a.cloudflare, null) != null && !contains(keys(local.cloudflare.roles), try(tostring(a.cloudflare), "-"))],
    flatten([for t, a in local.access : [for r in try(a.google, []) : "${t}: google ${r} is not a key of identity.admin_roles" if !contains(keys(local.identity.admin_roles), r)]]),
    [for t in local.github.owners : "github.owners: ${t} is not a team under access" if !contains(keys(local.access), t)],
  )

  bad_releases = concat(
    [for k, v in local.deploys_from : "environments.${k}: deploys_from must be main or release" if !contains(["main", "release"], v)],
    length(local.release_envs) == 0 ? [] : (
      local.release_source == null
      ? ["releases.source_env: set it to the environment release images come from (${length(local.main_envs) == 0 ? "no environment deploys from main" : "more than one deploys from main"})"]
      : contains(local.main_envs, local.release_source) ? [] : ["releases.source_env ${local.release_source} must be an environment that deploys from main"]
    ),
    [
      for name, s in local.deployed : "${name}: runs in an environment that deploys from release tags, so it must also run in ${local.release_source}, where its releases come from"
      if local.release_source != null && anytrue([for e in s.envs : contains(local.release_envs, e)]) && !contains(s.envs, coalesce(local.release_source, "-"))
    ],
    [for p in local.github.tag_ruleset.patterns : "github.tag_ruleset.patterns: ${p} must be letters, digits, dots, dashes, underscores or slashes ending in *, such as v*" if !can(regex("^[A-Za-z0-9._/-]+\\*$", p))],
    local.releases_in.keep_images >= 10 ? [] : ["releases.keep_images must be at least 10"],
  )

  bad_github = concat(
    local.ci_repo == null || contains(keys(local.github.repos), coalesce(try(local.ci_settings.repo, null), "-"))
    ? [] : ["ci.repo ${try(local.ci_settings.repo, "")} must be listed under github.repos, so its rules and required checks are managed"],
    try(length(local.ci_settings.plan_workflows) > 0, false) ? [] : ["ci.plan_workflows must list at least one workflow, or nothing can plan"],
    [for w in try(tolist(local.ci_settings.plan_workflows), []) : "ci.plan_workflows: ${w} must name one workflow at a tag or branch, like acme/workflows/.github/workflows/terraform-plan.yml@refs/tags/v*"
    if !can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+/\\.github/workflows/[A-Za-z0-9._-]+\\.ya?ml@refs/(tags|heads)/[^*?]+\\*?$", w))],
    can(tolist(local.ci_settings.plan_buckets)) ? [] : ["ci.plan_buckets must be a list of bucket names"],
    [for b in try(tolist(local.ci_settings.plan_buckets), []) : "ci.plan_buckets: ${b} is not a bucket name" if !can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", b))],
    try(length(local.ci_settings.apply_workflows) > 0, false) ? [] : ["ci.apply_workflows must list at least one workflow, or nothing can apply"],
    [for w in try(tolist(local.ci_settings.apply_workflows), []) : "ci.apply_workflows: ${w} must name one workflow at a tag or branch, like acme/workflows/.github/workflows/terraform-apply.yml@refs/tags/v*"
    if !can(regex("^[A-Za-z0-9-]+/[A-Za-z0-9._-]+/\\.github/workflows/[A-Za-z0-9._-]+\\.ya?ml@refs/(tags|heads)/[^*?]+\\*?$", w))],
    local.github.moving_from_free && local.github.plan == "free" ? ["moving_from_free goes with the plan you move to: set plan: team or enterprise too"] : [],
    [for name, r in local.github.repos : "${name}: visibility must be private, public or internal" if !contains(["private", "public", "internal"], try(r.visibility, "private"))],
    flatten([for name, r in local.github.repos : [
      for t, perm in try(r.teams, {}) : "${name}: teams.${t} must be a team under access with github set, and one of none, ${join(", ", local.github_roles)}"
      if !contains(keys(local.github_teams), "team-${t}") || !contains(concat(["none"], local.github_roles), perm)
    ]]),
    [
      for login in distinct([for p in local.people : lower(p.github) if p.github != null]) : "github username ${login} is used by more than one person"
      if length([for p in local.people : p if p.github != null && lower(coalesce(p.github, "-")) == login]) > 1
    ],
    [
      for name, repo in local.service_repo : "services.${name}: repo ${repo} must be listed under github.repos, so its environments and required checks are managed"
      if try(local.github.org, null) != null && repo != null && !contains(keys(local.github.repos), coalesce(repo, "-"))
    ],
  )

  bad_runners = concat(
    contains(local.runner_packages, local.runners_in.package) ? [] : ["ci.runners.package must be ${join(", ", local.runner_packages)}"],
    [for c in keys(local.runners_in.classes) : "ci.runners.classes.${c}: the classes are ${join(", ", local.runner_classes)}" if !contains(local.runner_classes, c)],
    [for c in keys(local.runners_in.onprem.classes) : "ci.runners.onprem.classes.${c}: the classes are ${join(", ", local.runner_classes)}" if !contains(local.runner_classes, c)],
    [for c, p in local.runners_in.onprem.classes : "ci.runners.onprem.classes.${c}: no pool ${p} under onprem.pools" if p != null && !contains(keys(local.onprem_pools), coalesce(p, "-"))],
    [for c, p in local.runners_in.onprem.classes : "ci.runners.onprem.classes.${c}: a docker pool has no Docker inside its jobs, so it can't run the ${c} class" if contains(["docker", "build"], c) && try(local.onprem_pools[p].runtime, null) == "docker"],
    local.runners_codebuild && local.github.org == null ? ["ci.runners.package hybrid needs github.org"] : [],
    (local.runners_in.onprem.github_app_id == null) == (local.runners_in.onprem.github_app_installation_id == null) ? [] : ["ci.runners.onprem needs both github_app_id and github_app_installation_id, or neither"],
    length(local.runner_labels_onprem) > 0 && !local.runner_app ? concat(
      [for name, m in local.onprem_machines : "ci.runners.onprem.machines.${name} needs a certificate before connected: true. Run its key command on it, and paste what it prints" if m.certificate == null],
      local.runners_in.onprem.controller_certificate == null && length([for c, p in local.runners_in.onprem.classes : c if p != null && contains(local.orchard_pools, coalesce(p, "-"))]) > 0
      ? ["ci.runners.onprem needs controller_certificate before connected: true. install-controller.sh prints it on the controller Mac"] : [],
    ) : [],
    [for name, c in local.runner_certificates : "ci.runners.onprem: the certificate of ${name} must be the one line that starts with MII, as its key command printed it" if !(length(c) >= 200 && length(c) <= 4000 && can(regex("^MII[A-Za-z0-9+/]+={0,2}$", c)))],
    contains(keys(local.onprem_machines), "access-portal") ? ["ci.runners.onprem.machines.access-portal: that name is the access portal's. Pick another"] : [],
    contains(keys(local.onprem_machines), "orchard") && local.runners_in.onprem.controller_certificate != null ? ["ci.runners.onprem.machines.orchard: that name is the Orchard controller's. Pick another"] : [],
    local.runners_onprem && local.runners_in.onprem.orchard_url == null && length([for c, p in local.runners_in.onprem.classes : c if p != null && contains(local.orchard_pools, coalesce(p, "-"))]) > 0
    ? ["ci.runners.onprem needs orchard_url for its tart and vetu pools"] : [],
    local.runners_in.onprem.orchard_url == null || startswith(coalesce(local.runners_in.onprem.orchard_url, "-"), "https://") ? [] : ["ci.runners.onprem.orchard_url must start with https://"],
    flatten([for name, p in local.onprem_pools : concat(
      can(regex("^[a-z][a-z0-9-]{1,19}$", name)) ? [] : ["ci.runners.onprem.pools.${name}: name must be 2-20 lowercase letters, digits or dashes"],
      contains(["macos", "linux"], p.os) ? [] : ["ci.runners.onprem.pools.${name}: os must be macos or linux"],
      contains(["tart", "vetu", "docker"], p.runtime) && !(p.os == "macos" && p.runtime != "tart") ? [] : ["ci.runners.onprem.pools.${name}: runtime must be tart (Mac workers, macos or linux VMs), vetu (Linux workers, linux VMs) or docker (linux containers on any machine with Docker)"],
      p.image != null || p.runtime == "docker" ? [] : ["ci.runners.onprem.pools.${name}: image is required (a Tart or Vetu VM image)"],
      p.image == null || p.runtime != "docker" ? [] : ["ci.runners.onprem.pools.${name}: image is for tart and vetu VMs; a docker pool's machines build their own"],
      p.runtime != "docker" || length(p.worker_labels) == 0 ? [] : ["ci.runners.onprem.pools.${name}: worker_labels are Orchard's; a docker pool runs on every machine whose bridge serves it"],
      p.max >= 1 && p.idle >= 0 && p.idle <= p.max ? [] : ["ci.runners.onprem.pools.${name}: need 0 <= idle <= max and max >= 1"],
      p.cpu >= 1 && p.memory_mb >= 1024 ? [] : ["ci.runners.onprem.pools.${name}: cpu must be 1 or more and memory_mb 1024 or more"],
    )]),
    flatten([for name, m in local.onprem_machines : concat(
      can(regex("^[a-z][a-z0-9-]{0,19}$", name)) ? [] : ["ci.runners.onprem.machines.${name}: name must be 1-20 lowercase letters, digits or dashes, starting with a letter"],
      contains(["windows", "macos", "linux"], m.os) ? [] : ["ci.runners.onprem.machines.${name}: os must be windows, macos or linux"],
      length(m.pools) > 0 ? [] : ["ci.runners.onprem.machines.${name}: serves no pool. Add one with runtime: docker under onprem.pools"],
      [for p in keys(m.pools) : "ci.runners.onprem.machines.${name}: ${p} is not a pool with runtime: docker" if try(local.onprem_pools[p].runtime, null) != "docker"],
      [for p, s in m.pools : "ci.runners.onprem.machines.${name}: need 0 <= idle <= max and max >= 1" if try(s.max < 1 || s.idle < 0 || s.idle > s.max, false)],
    )]),
  )

  bad_sign_in = concat(
    local.cloudflare.google_saml == null || local.cloudflare.google_idp_client_id == null ? [] : ["set google_saml or google_idp_client_id, not both"],
    local.cloudflare.google_saml == null || alltrue([for k in ["sso_url", "entity_id", "certificate"] : try(local.cloudflare.google_saml[k], null) != null])
    ? [] : ["google_saml needs sso_url, entity_id and certificate, from the Google SAML app's details"],
    local.cloudflare.google_saml == null || startswith(try(tostring(local.cloudflare.google_saml.sso_url), ""), "https://")
    ? [] : ["google_saml.sso_url must be the https:// SSO URL Google shows"],
    local.cloudflare.google_saml == null || local.cloudflare.team != null ? [] : ["google_saml needs cloudflare.team, the Zero Trust team name"],
    local.cloudflare.team == null || can(regex("^[a-z0-9][a-z0-9-]*$", coalesce(local.cloudflare.team, "-"))) ? [] : ["team must be the team name alone, such as acme, not a URL"],
    [for c in values(local.ci.github_access.portal) : "access_portal.certificate must be the one line that starts with MII, as machine.py printed it" if !(length(c) >= 200 && length(c) <= 4000 && can(regex("^MII[A-Za-z0-9+/]+={0,2}$", c)))],
  )

  bad_sites = flatten([
    for name, s in local.sites : concat(
      can(regex("^[a-z][a-z0-9-]{1,19}$", name)) ? [] : ["${name}: name must be 2-20 lowercase letters, digits or dashes"],
      s.repo != null && contains(keys(local.github.repos), coalesce(s.repo, "-")) ? [] : ["${name}: repo ${coalesce(s.repo, "(none)")} must be listed under github.repos"],
      s.host == null || endswith(coalesce(s.host, "-"), ".${local.client.domain}") || s.host == local.client.domain ? [] : ["${name}: host ${coalesce(s.host, "")} must be in ${local.client.domain}"],
      contains(["main", "release"], s.deploys_from) ? [] : ["${name}: deploys_from must be main or release"],
      contains(["none", "previews", "all"], s.protect) ? [] : ["${name}: protect must be none, previews or all"],
      s.protect != "all" || local.cf_access_on ? [] : ["${name}: protect: all needs Zero Trust with a Google sign-in (cloudflare.google_saml or google_idp_client_id)"],
      [for r in s.allow : "${name}: allow names ${r}, which isn't in cloudflare.roles" if !contains(keys(local.cloudflare.roles), r)],
      [for t in s.teams : "${name}: teams: no team ${t} in the access matrix" if !contains(keys(local.access), t)],
    )
  ])

  cidrs = concat([local.network.hub_cidr], [for e in local.environments : e.cidr])
  # Two CIDRs overlap when their networks match at the shorter prefix length.
  cidr_overlaps = flatten([
    for i, a in local.cidrs : [
      for j, b in local.cidrs : "${a} and ${b}"
      if i < j && cidrsubnet("${split("/", a)[0]}/${min(tonumber(split("/", a)[1]), tonumber(split("/", b)[1]))}", 0, 0) == cidrsubnet("${split("/", b)[0]}/${min(tonumber(split("/", a)[1]), tonumber(split("/", b)[1]))}", 0, 0)
    ]
  ])

  long_permission_sets = [for n in concat(keys(local.permission_sets), keys(local.sandbox_permission_sets)) : n if length(n) > 32]

  bad_services = flatten([
    for name, s in local.services_all : concat(
      can(regex("^[a-z][a-z0-9-]{1,19}$", name)) ? [] : ["${name}: name must be 2-20 lowercase letters, digits or dashes"],
      contains(["ecs-service", "cloudflare", "tunnel"], try(s.type, "ecs-service")) ? [] : ["${name}: type must be ecs-service, cloudflare or tunnel"],
      [for e in try(s.envs, []) : "${name}: unknown environment ${e}" if !contains(local.env_names, e)],
    )
  ])
  # Hosts already in use in the zone, by what uses them.
  taken_hosts = concat(
    [for n, x in local.sites : { host = x.host, by = "sites.${n}" } if x.host != null],
    [for n, a in local.cloudflare.access_apps : { host = a.host, by = "cloudflare.access_apps.${n}" }],
    local.cloudflare.access_portal.host == null ? [] : [{ host = local.cloudflare.access_portal.host, by = "cloudflare.access_portal" }],
    [for n, t in local.tunnel_services : { host = t.host, by = "services.${n}" }],
    [for k, a in local.cf_apps : { host = a.host, by = "services.${a.name} in ${a.env}" }],
    [for k, s in local.services : { host = s.host, by = "services.${s.name} in ${s.env}" }],
  )
  # A container service's address. An Access app may share it, to put a sign-in
  # in front, but only where Cloudflare's proxy runs: its free certificate stops
  # one level below the domain, so api.dev.<domain> skips it, and the sign-in.
  bad_service_hosts = flatten([for k, s in local.services : concat(
    [for h in local.taken_hosts : "${k}: ${s.host} is also used by ${h.by}"
    if h.host == s.host && h.by != "services.${s.name} in ${s.env}" && !startswith(h.by, "cloudflare.access_apps.")],
    [for n, a in local.cloudflare.access_apps : "${k}: cloudflare.access_apps.${n} can't ask for a sign-in at ${s.host}, because containers in ${s.env} are reached without Cloudflare's proxy"
      if local.env_subdomain[s.env] != "" && (split("/", a.host)[0] == s.host
    || startswith(a.host, "*.") && endswith(s.host, trimprefix(split("/", a.host)[0], "*")))],
  )])
  zero_trust_ready = local.cloudflare.zero_trust && local.cf_sign_in != null && local.cloudflare.team != null
  ecs_only_fields  = ["port", "database", "cache", "scale", "env_overrides", "envs", "cpu", "memory", "health_check", "architecture", "repo"]

  bad_tunnels = concat(
    flatten([for name, t in local.tunnels_in : concat(
      can(regex("^[a-z][a-z0-9-]{1,19}$", name)) ? [] : ["tunnels.${name}: name must be 2-20 lowercase letters, digits or dashes"],
      local.tunnels[name].replicas >= 1 ? [] : ["tunnels.${name}: replicas must be 1 or more"],
    )]),
    flatten([for name, s in local.tunnel_services_in : concat(
      local.tunnel_services[name].tunnel != null && contains(keys(local.tunnels_in), coalesce(local.tunnel_services[name].tunnel, "-")) ? [] : ["services.${name}: tunnel must name a key under tunnels"],
      can(regex("^https?://[^/\\s]+$", coalesce(local.tunnel_services[name].origin, "-"))) ? [] : ["services.${name}: origin must be http:// or https:// with a host and an optional port, as the replicas reach it"],
      can(regex("^https?://(localhost|127\\.[0-9.]+|\\[::1\\])(:|$)", coalesce(local.tunnel_services[name].origin, "-"))) && try(local.tunnels[local.tunnel_services[name].tunnel].replicas, 1) > 1
      ? ["services.${name}: origin is localhost, but tunnel ${local.tunnel_services[name].tunnel} has more than one replica; use the app's LAN address so every replica reaches it"] : [],
      endswith(local.tunnel_services[name].host, ".${local.client.domain}") || local.tunnel_services[name].host == local.client.domain ? [] : ["services.${name}: host ${local.tunnel_services[name].host} must be in ${local.client.domain}"],
      length([for h in local.taken_hosts : h if h.host == local.tunnel_services[name].host]) == 1 ? [] : ["services.${name}: host ${local.tunnel_services[name].host} is also used by ${join(", ", [for h in local.taken_hosts : h.by if h.host == local.tunnel_services[name].host && h.by != "services.${name}"])}"],
      contains(["internal", "external"], local.tunnel_services[name].exposure) ? [] : ["services.${name}: exposure must be internal or external"],
      [for f in local.ecs_only_fields : "services.${name}: ${f} is for ecs-service services, not tunnel ones" if can(s[f])],
      can(regex("^[A-Za-z0-9._-]+$", coalesce(try(s.origin_ca, null), "x"))) ? [] : ["services.${name}: origin_ca must be a file name, without a path"],
      local.tunnel_services[name].internal ? concat(
        [for r in try(tolist(s.allow), local.gp_tunnel.allow) : "services.${name}: allow: no Cloudflare role ${r}" if !contains(keys(local.cloudflare.roles), r)],
        [for t in try(tolist(s.teams), local.gp_tunnel.teams) : "services.${name}: teams: no team ${t} in the access matrix" if !contains(keys(local.access), t)],
        length(local.tunnel_services[name].access_groups) > 0 ? [] : ["services.${name}: an internal app must allow at least one Cloudflare role or team"],
        !local.tunnel_services[name].enabled || local.zero_trust_ready ? [] : ["services.${name}: an internal app needs Zero Trust sign-in (cloudflare.team and google_saml or google_idp_client_id), or it would be published with no login"],
        ) : concat(
        can(s.allow) || can(s.teams) ? ["services.${name}: an external app is public, so allow and teams don't apply; remove them or set exposure: internal"] : [],
        local.tunnel_services[name].rate_limit.requests >= 1 ? [] : ["services.${name}: rate_limit.requests must be a number of 1 or more"],
        contains(local.rl_plan.periods, local.tunnel_services[name].rate_limit.period) ? [] : ["services.${name}: rate_limit.period on the ${local.cloudflare.plan} plan must be one of ${join(", ", [for v in local.rl_plan.periods : "${v}s"])}"],
        contains(local.rl_plan.timeouts, local.tunnel_services[name].rate_limit.timeout) ? [] : ["services.${name}: rate_limit.timeout on the ${local.cloudflare.plan} plan must be one of ${join(", ", [for v in local.rl_plan.timeouts : "${v}s"])}"],
      ),
    )]),
    local.runners_in.onprem.tunnel == null || contains(keys(local.tunnels_in), coalesce(local.runners_in.onprem.tunnel, "-")) ? [] : ["ci.runners.onprem.tunnel: no tunnel ${local.runners_in.onprem.tunnel} under tunnels"],
    local.runners_onprem && local.runners_in.onprem.orchard_url != null && length(local.tunnels_in) > 1 && local.runners_in.onprem.tunnel == null
    ? ["ci.runners.onprem.tunnel: there is more than one tunnel, so name the one on the Orchard controller's network"] : [],
  )

  cf_app_fields = ["type", "repo", "envs", "env_overrides", "host", "database", "location", "jurisdiction", "health_check", "exposure", "allow", "teams", "session"]
  bad_cf_apps = concat(
    length(local.cf_apps_in) == 0 || try(local.cloudflare.account_id, null) != null ? [] : ["a Cloudflare app needs cloudflare.account_id"],
    flatten([for name, s in local.cf_apps_in : [
      for f in distinct(concat(keys(s), flatten([for o in values(try(s.env_overrides, {})) : keys(o)]))) : "services.${name}: ${f} isn't a setting of a cloudflare service. They are ${join(", ", local.cf_app_fields)}"
      if !contains(local.cf_app_fields, f)
    ]]),
    flatten([for k, a in local.cf_apps_raw : concat(
      contains([true, false], a.database) ? [] : ["${k}: database must be true or false. A Cloudflare app has a D1 database of its own"],
      a.location == null || contains(["wnam", "enam", "weur", "eeur", "apac", "oc"], coalesce(a.location, "-")) ? [] : ["${k}: location must be wnam, enam, weur, eeur, apac or oc"],
      a.jurisdiction == null || contains(["eu", "us", "fedramp"], coalesce(a.jurisdiction, "-")) ? [] : ["${k}: jurisdiction must be eu, us or fedramp"],
      a.location == null || a.jurisdiction == null ? [] : ["${k}: set location or jurisdiction, not both"],
      can(regex("^/[A-Za-z0-9._/-]*$", a.health_check)) ? [] : ["${k}: health_check must be a path, such as /healthz"],
      contains(["internal", "external"], local.cf_exposure[k]) ? [] : ["${k}: exposure must be internal or external"],
      local.cf_exposure[k] != "internal" || local.cf_access_on ? [] : ["${k}: exposure: internal needs Zero Trust with a Google sign-in (cloudflare.google_saml or google_idp_client_id), or it would be published with no login"],
      [for r in a.allow : "${k}: allow names ${r}, which isn't in cloudflare.roles" if !contains(keys(local.cloudflare.roles), r)],
      [for t in a.teams : "${k}: teams: no team ${t} in the access matrix" if !contains(keys(local.access), t)],
      endswith(local.cf_apps[k].host, ".${local.client.domain}") || local.cf_apps[k].host == local.client.domain ? [] : ["${k}: host ${local.cf_apps[k].host} must be in ${local.client.domain}"],
      length([for h in local.taken_hosts : h if h.host == local.cf_apps[k].host]) == 1 ? [] : ["${k}: host ${local.cf_apps[k].host} is also used by ${join(", ", [for h in local.taken_hosts : h.by if h.host == local.cf_apps[k].host && h.by != "services.${a.name} in ${a.env}"])}"],
      # Cloudflare's limit for a Worker's name.
      length(local.cf_apps[k].worker) <= 63 ? [] : ["${k}: ${local.cf_apps[k].worker} is over Cloudflare's 63 characters; shorten the environment or service name"],
    )]),
  )

  bad_databases = flatten([
    for name, d in local.databases_in : concat(
      can(regex("^[a-z][a-z0-9-]{1,19}$", name)) ? [] : ["${name}: name must be 2-20 lowercase letters, digits or dashes"],
      contains(["rds", "aurora-serverless"], try(d.mode, local.gp_db.mode)) ? [] : ["${name}: mode must be rds or aurora-serverless"],
      [for e in try(d.envs, []) : "${name}: unknown environment ${e}" if !contains(local.env_names, e)],
    )
  ])
  missing_databases = [
    for k, s in local.services : "${k} uses ${s.database}"
    if s.database != null && !contains(keys(local.databases), coalesce(s.database, "-"))
  ]
  eviction_policies = ["noeviction", "allkeys-lru", "allkeys-lfu", "allkeys-random", "volatile-lru", "volatile-lfu", "volatile-random", "volatile-ttl"]
  bad_caches = concat(
    flatten([for name, c in local.caches_in : concat(
      # ElastiCache allows 40 characters: aws-<env>-<name>-redis.
      can(regex("^[a-z]([a-z0-9]|-[a-z0-9]){1,19}$", name)) && length(name) <= 20 ? [] : ["caches.${name}: name must be 2-20 lowercase letters or digits, with single dashes between them"],
      [for e in try(c.envs, []) : "caches.${name}: unknown environment ${e}" if !contains(local.env_names, e)],
    )]),
    flatten([for k, c in local.caches : concat(
      contains(local.eviction_policies, c.eviction) ? [] : ["${k}: eviction must be one of ${join(", ", local.eviction_policies)}"],
      try(c.copies >= 1 && c.copies <= 6 && floor(c.copies) == c.copies, false) ? [] : ["${k}: copies must be 1 to 6"],
      can(regex("^cache\\.", c.size)) ? [] : ["${k}: size must be an ElastiCache node type, such as cache.t4g.small"],
      can(regex("^[0-9]+\\.[0-9]+$", c.version)) ? [] : ["${k}: version must be a Valkey version in quotes, such as \"9.0\""],
      length(c.identifier) <= 40 ? [] : ["${k}: ${c.identifier} is over ElastiCache's 40 characters; shorten the environment or cache name"],
    )]),
    [for k, s in local.services : "${k} uses the cache ${s.cache}, which doesn't run in the same environment"
    if s.cache != null && !contains(keys(local.caches), coalesce(s.cache, "-"))],
  )
  long_names = [
    for n in concat(
      [for s in values(local.services) : s.target_group],
      [for s in values(local.services) : s.alt_target_group if s.alt_target_group != null],
      [for p in values(local.ecs_platforms) : p.load_balancer],
    ) : n if length(n) > 32
  ]

  unknown_features = flatten([
    for g, v in try(local.c.features, {}) : (
      contains(keys(local.d.features), g)
      ? [for k in keys(v) : "features.${g}.${k}" if !contains(keys(local.d.features[g]), k)]
      : ["features.${g}"]
    )
  ])

  f = local.features
  bad_features = concat(
    [for p in local.f.security.guardduty_protections : "security.guardduty_protections: unknown plan ${p}; the plans are ${join(", ", keys(local.guardduty_plans))}" if !contains(keys(local.guardduty_plans), p)],
    !local.f.security.guardduty || local.security.admin_account != null ? [] : ["security.guardduty runs from the security-audit account, so aws.accounts must keep it"],
    contains(["GOVERNANCE", "COMPLIANCE"], local.f.logs.lock_mode) ? [] : ["logs.lock_mode must be GOVERNANCE or COMPLIANCE"],
    local.f.logs.archive_after_days < local.f.logs.retention_days ? [] : ["logs.archive_after_days must be less than logs.retention_days"],
    local.f.logs.org_trail || !local.f.logs.trail_data_events ? [] : ["logs.trail_data_events needs logs.org_trail"],
    local.f.backup.vault_lock == null || contains(["GOVERNANCE", "COMPLIANCE"], coalesce(local.f.backup.vault_lock, "-")) ? [] : ["backup.vault_lock must be null, GOVERNANCE or COMPLIANCE"],
    !local.f.backup.copy_to_backup_account || local.f.org.backup_account ? [] : ["backup.copy_to_backup_account needs org.backup_account"],
    local.f.backup.plan || !(local.f.backup.copy_to_backup_account || local.f.backup.copy_region != null || local.f.backup.restore_testing) ? [] : ["backup copies and restore testing need backup.plan"],
    # The region must be one the organization allows.
    local.f.backup.copy_region == null || (contains(local.client.regions.allowed, coalesce(local.f.backup.copy_region, "-")) && local.f.backup.copy_region != local.client.regions.primary)
    ? [] : ["backup.copy_region must be a second region listed in client.regions.allowed"],
    local.f.database.backup_days >= 1 && local.f.database.backup_days <= 35 ? [] : ["database.backup_days must be 1-35"],
    contains([0, 1, 5, 10, 15, 30, 60], local.f.database.monitoring_seconds) ? [] : ["database.monitoring_seconds must be 0, 1, 5, 10, 15, 30 or 60"],
    contains(["standard", "advanced"], local.f.database.insights) ? [] : ["database.insights must be standard or advanced"],
    contains(["rolling", "blue-green", "canary"], local.f.service.deployment) ? [] : ["service.deployment must be rolling, blue-green or canary"],
    contains(["disabled", "enabled", "enhanced"], local.f.service.container_insights) ? [] : ["service.container_insights must be disabled, enabled or enhanced"],
    local.f.service.min_tasks >= 1 ? [] : ["service.min_tasks must be at least 1"],
    [for ou in local.f.org.extra_ous : "org.extra_ous: unknown OU ${ou}" if !contains(["Suspended", "Sandbox", "PolicyStaging"], ou)],
    local.f.billing.budget_usd == null || try(local.f.billing.budget_usd > 0, false) ? [] : ["billing.budget_usd must be null or a positive amount"],
    local.f.billing.budget_usd == null || contains(keys(local.accounts), "mgmt") ? [] : ["billing.budget_usd needs the mgmt account, whose root address gets the alert"],
  )

  bad_scale = [
    for k, s in local.services : "${k}: min ${s.scale.min} is above max ${s.scale.max}"
    if s.scale.min > s.scale.max
  ]
  bad_deployments = [
    for k, s in local.services : "${k}: deployment ${s.deployment}"
    if !contains(["rolling", "blue-green", "canary"], s.deployment)
  ]

  bad_status = [for p in local.people : "${p.email}: ${p.declared}" if !contains(["active", "suspended"], p.declared)]
  duplicate_people = [
    for e in distinct([for p in local.people : p.email]) : e
    if length([for p in local.people : p if p.email == e]) > 1
  ]

  # GitHub Free can't protect main in private repos.
  unenforced_protected_envs = (
    local.github.plan == "free" && !try(local.github.unenforced_main_ok, false)
    ? local.protected_envs : []
  )
}
