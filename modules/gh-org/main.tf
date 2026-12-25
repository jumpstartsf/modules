# A GitHub organization set up from jumpstart.yaml: its settings, members and
# teams, repos and who can reach them, and the rules that protect main and
# release tags. Changes made by hand in GitHub are put back on the next apply.

locals {
  gh   = var.github
  rs   = var.github.default_branch_ruleset
  tags = var.github.tag_ruleset
  # Organization rulesets need a paid plan. Public repos carry the same rules
  # themselves, which GitHub enforces on every plan.
  paid         = var.github.plan != "free"
  public_repos = { for n, r in local.gh.repos : n => r if r.visibility == "public" }

  # GitHub makes owners team maintainers, and needs one in every team, so
  # owners or a team's first member are maintainers.
  team_roles = { for k, t in local.gh.teams : k => {
    for i, m in t.members : m => (
      lookup(local.gh.members, m, "member") == "admin"
      || (i == 0 && length([for x in t.members : x if lookup(local.gh.members, x, "member") == "admin"]) == 0)
    ) ? "maintainer" : "member"
  } }

  merge_methods = local.gh.merge.squash_only ? ["squash"] : ["merge", "squash", "rebase"]

  # "<repo>/<env>" -> the branches or tags that may deploy to it.
  environments = merge(concat([{}], [
    for repo, r in local.gh.repos : { for env, e in r.environments : "${repo}/${env}" => merge(e, { repo = repo, env = env }) }
  ])...)
  # "<repo>/<env>/<NAME>" -> value. Account variables hold an account's ID.
  environment_variables = merge(concat([{}], [
    for k, e in local.environments : merge(
      { for n, v in try(e.variables, {}) : "${k}/${n}" => { key = k, name = n, value = v } if v != null },
      { for n, a in try(e.account_variables, {}) : "${k}/${n}" => { key = k, name = n, value = var.account_ids[a] } if contains(keys(var.account_ids), a) },
    )
  ])...)
  # "<repo>/<NAME>" -> value, for jobs outside any environment.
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
  # GitHub Actions' app ID, so a required check must come from a workflow.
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

# Someone has to turn on two-factor authentication by hand, in the org's
# Authentication security settings. The plan warns until then, or fails with
# SOC 2 enforced. Keep this data source at the top level: inside the check, it
# would count as a change on every plan.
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

# Without a release app, anyone with write access can release.
check "release_tags_guarded" {
  assert {
    condition     = !local.gh.release_tags_unguarded
    error_message = "Anyone with write access can create a release tag, and a release tag deploys to production. Create the release GitHub App and set github.release_app_id (docs/releases.md)."
  }
}

# While an org moves from Free to a paid plan, AWS trusts more than it needs.
check "moved_from_free" {
  assert {
    condition     = !try(local.gh.moving_from_free, false)
    error_message = "AWS still trusts main and release tags directly, as on GitHub Free. Once the workflows run in their GitHub environments, remove github.moving_from_free (docs/github-plans.md)."
  }
}

# Members and owners. Someone removed or suspended leaves the org on the next
# apply. People Terraform never added are left alone.
resource "github_membership" "this" {
  for_each = local.gh.members
  username = each.key
  role     = each.value
}

# ---- Teams -------------------------------------------------------------------
# team-<team>. Members added by hand are removed on the next apply.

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
# Squash merge only, and branches are deleted on merge. Removing a repo from
# config archives it; it is never deleted.
#
# Merge settings are set once and then checked below, because a read-only plan
# can't see them.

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
  # All three off means these credentials can't see the settings: skip the
  # repo.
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

# Who can reach each repo: teams, and people with an active grant. Access added
# by hand is removed.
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
# Each accepts deploys from main only, or from release tags only, and admins
# can't bypass that.

resource "github_repository_environment" "this" {
  for_each    = local.environments
  repository  = github_repository.this[each.value.repo].name
  environment = each.value.env

  # GitHub Team has no such switch in private repos and always reports true.
  # A deploy from the wrong branch or tag is still refused, for admins too.
  can_admins_bypass = local.gh.plan == "team" && local.gh.repos[each.value.repo].visibility != "public"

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

# The account and region each environment deploys to.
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

# Every repo's default branch: changes only through an approved pull request,
# no force-push or deletion, squash merges only.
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

# Release tags can't be moved or deleted.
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

# Each repo's required checks, and a public repo's default-branch rules.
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
    deletion                = each.value.visibility == "public" ? local.rs.block_deletion : null
    non_fast_forward        = each.value.visibility == "public" ? local.rs.block_force_push : null
    required_linear_history = each.value.visibility == "public" ? local.rs.required_linear_history : null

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
      for_each = each.value.visibility == "public" ? [1] : []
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

# The default-branch rules of public repos with no required checks.
resource "github_repository_ruleset" "public_default_branch" {
  for_each    = { for n, r in local.public_repos : n => r if length(r.required_checks) == 0 }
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

# Public repos' release tags.
resource "github_repository_ruleset" "public_tags" {
  for_each    = length(local.tags.patterns) > 0 ? local.public_repos : {}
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

moved {
  from = github_repository_ruleset.free_default_branch
  to   = github_repository_ruleset.public_default_branch
}

moved {
  from = github_repository_ruleset.free_tags
  to   = github_repository_ruleset.public_tags
}
