# The GitHub org: settings, teams and their members, who belongs to the org
# and who owns it, the repos Jumpstart manages with who can reach each, and the
# rulesets that guard default branches and release tags. Everything comes
# from jumpstart.yaml through the config module; access changed in GitHub's
# UI is put back on the next apply.

locals {
  gh   = var.github
  rs   = var.github.default_branch_ruleset
  tags = var.github.tag_ruleset
  # Org rulesets need GitHub Team or above; on Free, rulesets enforce on
  # public repos only, so each public repo gets its own.
  paid       = var.github.plan != "free"
  free_rules = local.paid ? {} : { for n, r in local.gh.repos : n => r if r.visibility == "public" }

  # GitHub makes an org owner a team maintainer, and promotes someone to
  # maintainer when a team has none; either way a plain member list would
  # never settle. So owners are maintainers, and in a team without owners the
  # first member is.
  team_roles = { for k, t in local.gh.teams : k => {
    for i, m in t.members : m => (
      lookup(local.gh.members, m, "member") == "admin"
      || (i == 0 && length([for x in t.members : x if lookup(local.gh.members, x, "member") == "admin"]) == 0)
    ) ? "maintainer" : "member"
  } }

  merge_methods = local.gh.merge.squash_only ? ["squash"] : ["merge", "squash", "rebase"]

  # "<repo>/<env>" -> the refs that may deploy to that GitHub environment.
  environments = merge(concat([{}], [
    for repo, r in local.gh.repos : { for env, e in r.environments : "${repo}/${env}" => merge(e, { repo = repo, env = env }) }
  ])...)
  # "<repo>/<env>/<NAME>" -> value: each environment's variables. Account
  # variables name an account key; their value is that account's ID.
  environment_variables = merge(concat([{}], [
    for k, e in local.environments : merge(
      { for n, v in try(e.variables, {}) : "${k}/${n}" => { key = k, name = n, value = v } if v != null },
      { for n, a in try(e.account_variables, {}) : "${k}/${n}" => { key = k, name = n, value = var.account_ids[a] } if contains(keys(var.account_ids), a) },
    )
  ])...)
  # "<repo>/<NAME>" -> value: repository variables, for jobs outside any
  # environment (pull request plans).
  repo_variables = merge(concat([{}], [
    for repo, r in local.gh.repos : merge(
      { for n, v in try(r.variables, {}) : "${repo}/${n}" => { repo = repo, name = n, value = v } if v != null },
      { for n, a in try(r.account_variables, {}) : "${repo}/${n}" => { repo = repo, name = n, value = var.account_ids[a] } if contains(keys(var.account_ids), a) },
      { for n, v in try(var.repo_variables[repo], {}) : "${repo}/${n}" => { repo = repo, name = n, value = v } },
    )
  ])...)
  environment_policies = merge(concat([{}], [
    for k, e in local.environments : merge(
      { for b in e.branches : "${k}/branch/${b}" => { key = k, branch = b, tag = null } },
      { for t in e.tags : "${k}/tag/${t}" => { key = k, branch = null, tag = t } },
    )
  ])...)
  # GitHub Actions' app ID: a required check must come from a workflow run,
  # not from a commit status anyone with write access can post.
  actions_app_id = 15368
}

# ---- Organization ------------------------------------------------------------

resource "github_organization_settings" "this" {
  billing_email                           = local.gh.billing_email
  default_repository_permission           = local.gh.org_settings.base_permission
  members_can_create_repositories         = local.gh.org_settings.members_can_create_private_repos || local.gh.org_settings.members_can_create_public_repos
  members_can_create_public_repositories  = local.gh.org_settings.members_can_create_public_repos
  members_can_create_private_repositories = local.gh.org_settings.members_can_create_private_repos
  members_can_create_pages                = false
  members_can_create_public_pages         = false
  members_can_create_private_pages        = false
  members_can_fork_private_repositories   = false
  has_organization_projects               = true
  has_repository_projects                 = false

  dependabot_alerts_enabled_for_new_repositories           = local.gh.org_settings.dependabot_alerts
  dependabot_security_updates_enabled_for_new_repositories = local.gh.org_settings.dependabot_security_updates
  dependency_graph_enabled_for_new_repositories            = true
}

# GitHub's API can't require two-factor authentication, so the plan warns
# until someone turns it on under the org's Authentication security settings.
# With SOC 2 enforced (compliance.soc2 in jumpstart.yaml), the plan fails
# instead. A top-level data source, not one nested in the check: Terraform
# plans a read of a nested one on every run, which -detailed-exitcode counts
# as a change, so the nightly drift check would always fail.
data "github_organization" "this" {
  name = local.gh.org

  lifecycle {
    postcondition {
      condition     = !try(local.gh.soc2_enforced, false) || self.two_factor_requirement_enabled
      error_message = "SOC 2 is enforced, and the ${local.gh.org} org doesn't require two-factor authentication. Turn it on at https://github.com/organizations/${local.gh.org}/settings/security (members without it are removed), or set compliance.soc2: readiness."
    }
  }
}

check "two_factor_required" {
  assert {
    condition     = !local.gh.org_settings.two_factor_required || data.github_organization.this.two_factor_requirement_enabled
    error_message = "Two-factor authentication isn't required in the ${local.gh.org} org. Turn it on under Settings > Authentication security; members without it are removed."
  }
}

# Without a release app, anyone with write access can push a release tag, and
# a release tag deploys to the environments that deploy from release tags.
check "release_tags_guarded" {
  assert {
    condition     = !local.gh.release_tags_unguarded
    error_message = "Anyone with write access can create a release tag, and a release tag deploys to production. Create the release GitHub App and set github.release_app_id (docs/releases.md)."
  }
}

# Members, and owners (role admin). Someone dropped from config, or suspended,
# leaves the org on the next apply; an owner grant that lapses turns back
# into membership. People Terraform never added (the account that created the
# org) are left alone.
resource "github_membership" "this" {
  for_each = local.gh.members
  username = each.key
  role     = each.value
}

# ---- Teams -------------------------------------------------------------------
# team-<team>, the same name as the Workspace people group. Membership is
# authoritative: anyone added by hand is removed on the next apply. A team
# maintainer can't keep a change either, for the same reason.

resource "github_team" "this" {
  for_each    = local.gh.teams
  name        = each.key
  description = each.value.description
  privacy     = "closed"
}

resource "github_team_members" "this" {
  for_each  = { for k, t in local.gh.teams : k => t if length(t.members) > 0 }
  team_slug = github_team.this[each.key].slug

  dynamic "members" {
    for_each = local.team_roles[each.key]
    content {
      username = members.key
      role     = members.value
    }
  }

  depends_on = [github_membership.this]
}

# ---- Repos -------------------------------------------------------------------
# Squash merge only, the PR title and body as the commit, branches deleted on
# merge. Removing a repo from config archives it on GitHub; it is never deleted.
#
# GitHub returns a repo's merge settings only to a caller with contents write,
# so the read-only app that plans pull requests and the nightly drift check
# reads them all as off and would report drift every time. Terraform sets them
# when it creates a repo and doesn't diff them after that; the
# merge_settings check below compares them on every plan and apply that can
# see them, which is any run with the write app.

resource "github_repository" "this" {
  for_each = local.gh.repos

  name        = each.key
  description = each.value.description
  visibility  = each.value.visibility
  topics      = each.value.topics

  has_issues   = true
  has_wiki     = false
  has_projects = false
  auto_init    = true

  allow_squash_merge          = true
  allow_merge_commit          = !local.gh.merge.squash_only
  allow_rebase_merge          = !local.gh.merge.squash_only
  allow_auto_merge            = false
  allow_update_branch         = true
  squash_merge_commit_title   = local.gh.merge.commit_title
  squash_merge_commit_message = local.gh.merge.commit_message
  delete_branch_on_merge      = local.gh.merge.delete_branch_on_merge

  archive_on_destroy = true

  lifecycle {
    ignore_changes = [
      allow_squash_merge, allow_merge_commit, allow_rebase_merge, allow_auto_merge,
      allow_update_branch, squash_merge_commit_title, squash_merge_commit_message,
      merge_commit_title, merge_commit_message, delete_branch_on_merge,
    ]
  }
}

locals {
  # GitHub keeps at least one merge method on, so all three reading off means
  # these credentials can't see the merge settings: skip that repo.
  merge_settings_drift = sort([
    for k, r in github_repository.this : k
    if(r.allow_squash_merge || r.allow_merge_commit || r.allow_rebase_merge) && (
      !r.allow_squash_merge
      || r.allow_merge_commit != !local.gh.merge.squash_only
      || r.allow_rebase_merge != !local.gh.merge.squash_only
      || r.allow_auto_merge
      || !r.allow_update_branch
      || r.squash_merge_commit_title != local.gh.merge.commit_title
      || r.squash_merge_commit_message != local.gh.merge.commit_message
      || r.delete_branch_on_merge != local.gh.merge.delete_branch_on_merge
    )
  ])
}

check "merge_settings" {
  assert {
    condition     = length(local.merge_settings_drift) == 0
    error_message = "Merge settings in ${join(", ", local.merge_settings_drift)} were changed by hand and no longer match the config. Terraform doesn't change them after it creates a repo: set them back under the repo's Settings > General > Pull Requests."
  }
}

# Who can reach each repo: the teams at their access-matrix permission, and
# people with an active grant. Authoritative: access added by hand is removed.
# Org owners reach every repo anyway.
resource "github_repository_collaborators" "this" {
  for_each   = local.gh.repos
  repository = github_repository.this[each.key].name

  dynamic "team" {
    for_each = each.value.teams
    content {
      team_id    = github_team.this[team.key].slug
      permission = team.value
    }
  }

  dynamic "user" {
    for_each = each.value.users
    content {
      username   = user.key
      permission = user.value
    }
  }

  depends_on = [github_membership.this]
}

# ---- Deployment environments ------------------------------------------------
# One GitHub environment per environment a repo deploys to, plus the apply
# environment on the code repo. Each takes deploys from main only, or from
# release tags only, and admins can't bypass that. The AWS roles behind them
# trust only their own environment, so a branch can't reach production.

resource "github_repository_environment" "this" {
  for_each    = local.environments
  repository  = github_repository.this[each.value.repo].name
  environment = each.value.env

  can_admins_bypass = false

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

resource "github_repository_environment_deployment_policy" "this" {
  for_each       = local.environment_policies
  repository     = github_repository_environment.this[each.value.key].repository
  environment    = github_repository_environment.this[each.value.key].environment
  branch_pattern = each.value.branch
  tag_pattern    = each.value.tag
}

# Each environment's variables: the account and region it deploys to, never
# a key (CI signs in with OIDC). Workflows read them as vars.AWS_ACCOUNT_ID
# and so on, so a caller holds no account IDs.
resource "github_actions_environment_variable" "this" {
  for_each      = local.environment_variables
  repository    = github_repository_environment.this[each.value.key].repository
  environment   = github_repository_environment.this[each.value.key].environment
  variable_name = each.value.name
  value         = each.value.value
}

resource "github_actions_variable" "this" {
  for_each      = local.repo_variables
  repository    = github_repository.this[each.value.repo].name
  variable_name = each.value.name
  value         = each.value.value
}

# ---- Rulesets ----------------------------------------------------------------

# Every repo's default branch, managed or not: changes only through a PR with
# approvals, no force-push or deletion, squash merges only.
resource "github_organization_ruleset" "default_branch" {
  count       = local.paid ? 1 : 0
  name        = "gh-org-default-branch-ruleset"
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
    repository_name {
      include = ["~ALL"]
      exclude = []
    }
  }

  rules {
    deletion                = local.rs.block_deletion
    non_fast_forward        = local.rs.block_force_push
    required_linear_history = local.rs.required_linear_history

    pull_request {
      required_approving_review_count   = local.rs.required_approvals
      dismiss_stale_reviews_on_push     = local.rs.dismiss_stale_reviews
      require_code_owner_review         = local.rs.require_code_owner_review
      require_last_push_approval        = local.rs.require_last_push_approval
      required_review_thread_resolution = false
      allowed_merge_methods             = local.merge_methods
    }
  }
}

# Release tags can't be moved or deleted once pushed (and, with
# restrict_creation, only the bypassing apps may create them). A release
# workflow that moves a tag on purpose bypasses with its GitHub App.
resource "github_organization_ruleset" "tags" {
  count       = local.paid && length(local.tags.patterns) > 0 ? 1 : 0
  name        = "gh-org-release-tags-ruleset"
  target      = "tag"
  enforcement = "active"

  conditions {
    ref_name {
      include = [for p in local.tags.patterns : "refs/tags/${p}"]
      exclude = []
    }
    repository_name {
      include = ["~ALL"]
      exclude = []
    }
  }

  rules {
    creation         = try(local.tags.restrict_creation, false)
    update           = true
    deletion         = true
    non_fast_forward = true
  }

  dynamic "bypass_actors" {
    for_each = toset(local.tags.bypass_app_ids)
    content {
      actor_id    = bypass_actors.value
      actor_type  = "Integration"
      bypass_mode = "always"
    }
  }
}

# Required checks differ per repo, so each repo that has some gets its own
# ruleset on top of the org's. On Free this ruleset also carries the
# default-branch rules for public repos.
resource "github_repository_ruleset" "default_branch" {
  for_each = {
    for n, r in local.gh.repos : n => r
    if length(r.required_checks) > 0 && (local.paid || r.visibility == "public")
  }
  name        = "gh-${each.key}-required-checks-ruleset"
  repository  = github_repository.this[each.key].name
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  rules {
    deletion                = local.paid ? null : local.rs.block_deletion
    non_fast_forward        = local.paid ? null : local.rs.block_force_push
    required_linear_history = local.paid ? null : local.rs.required_linear_history

    required_status_checks {
      strict_required_status_checks_policy = true
      dynamic "required_check" {
        for_each = toset(each.value.required_checks)
        content {
          context        = required_check.value
          integration_id = local.actions_app_id
        }
      }
    }

    dynamic "pull_request" {
      for_each = local.paid ? [] : [1]
      content {
        required_approving_review_count   = local.rs.required_approvals
        dismiss_stale_reviews_on_push     = local.rs.dismiss_stale_reviews
        require_code_owner_review         = local.rs.require_code_owner_review
        require_last_push_approval        = local.rs.require_last_push_approval
        required_review_thread_resolution = false
        allowed_merge_methods             = local.merge_methods
      }
    }
  }
}

# Free plan, public repos with no required checks: the default-branch rules.
resource "github_repository_ruleset" "free_default_branch" {
  for_each    = { for n, r in local.free_rules : n => r if length(r.required_checks) == 0 }
  name        = "gh-${each.key}-default-branch-ruleset"
  repository  = github_repository.this[each.key].name
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  rules {
    deletion                = local.rs.block_deletion
    non_fast_forward        = local.rs.block_force_push
    required_linear_history = local.rs.required_linear_history

    pull_request {
      required_approving_review_count   = local.rs.required_approvals
      dismiss_stale_reviews_on_push     = local.rs.dismiss_stale_reviews
      require_code_owner_review         = local.rs.require_code_owner_review
      require_last_push_approval        = local.rs.require_last_push_approval
      required_review_thread_resolution = false
      allowed_merge_methods             = local.merge_methods
    }
  }
}

resource "github_repository_ruleset" "free_tags" {
  for_each    = length(local.tags.patterns) > 0 ? local.free_rules : {}
  name        = "gh-${each.key}-release-tags-ruleset"
  repository  = github_repository.this[each.key].name
  target      = "tag"
  enforcement = "active"

  conditions {
    ref_name {
      include = [for p in local.tags.patterns : "refs/tags/${p}"]
      exclude = []
    }
  }

  rules {
    creation         = try(local.tags.restrict_creation, false)
    update           = true
    deletion         = true
    non_fast_forward = true
  }

  dynamic "bypass_actors" {
    for_each = toset(local.tags.bypass_app_ids)
    content {
      actor_id    = bypass_actors.value
      actor_type  = "Integration"
      bypass_mode = "always"
    }
  }
}
