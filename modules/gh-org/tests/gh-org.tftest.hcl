# From a client's jumpstart.yaml to what lands in GitHub, with the provider
# mocked. The config module's own tests check the config; these check that the
# resources enforce it. Run from modules/gh-org:  terraform test

mock_provider "github" {}

override_data {
  target = data.github_organization.this
  values = { two_factor_requirement_enabled = true }
}

run "acme" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }
}

run "acme_github" {
  variables {
    github      = run.acme.github
    account_ids = { dev-workloads = "111111111111", prod-workloads = "222222222222" }
  }

  # Acme has no release app yet, so only owners can tag a release.
  assert {
    condition = alltrue([for n in ["app"] :
      github_repository_ruleset.tag_owners[n].rules[0].creation && jsonencode([for a in github_repository_ruleset.tag_owners[n].bypass_actors : a.actor_type]) == jsonencode(["OrganizationAdmin"])
    ]) && !github_repository_ruleset.tags["app"].rules[0].creation && length(github_repository_ruleset.tags["app"].bypass_actors) == 0
    error_message = "Without a release app, only organization owners create release tags, and not even they move or delete one."
  }
  assert {
    condition     = jsonencode([for login, m in github_membership.this : login if m.role == "admin"]) == jsonencode(["leechen"])
    error_message = "Only the admin team owns the org."
  }
  assert {
    condition     = jsonencode([for t in github_repository_collaborators.this["app"].team : t.permission if t.team_id == github_team.this["team-ops"].slug]) == jsonencode(["maintain"])
    error_message = "Each team gets its access-matrix permission on the repo."
  }
  assert {
    condition     = jsonencode([for p in github_repository_environment_deployment_policy.this : [p.branch_pattern, p.tag_pattern] if p.environment == "prod"]) == jsonencode([[null, "v*"]])
    error_message = "Prod deploys from release tags only, never from a branch."
  }
  assert {
    condition     = alltrue([for e in github_repository_environment.this : e.can_admins_bypass])
    error_message = "GitHub Team has no admin bypass switch in private repos, so asking for one would show a change on every plan."
  }
  assert {
    condition     = one([for v in github_actions_environment_variable.this : v.value if v.environment == "prod" && v.variable_name == "AWS_ACCOUNT_ID"]) == "222222222222"
    error_message = "The prod environment deploys to the prod account."
  }
  assert {
    condition = alltrue([for name, repo in github_repository.this : alltrue([
      for r in github_repository_ruleset.pull_requests[name].rules :
      r.deletion && r.non_fast_forward && r.pull_request[0].required_approving_review_count >= 1
    ]) && github_repository_ruleset.pull_requests[name].enforcement == "active"])
    error_message = "Every default branch takes approved PRs only, with no force-push or deletion."
  }
  assert {
    condition = jsonencode(distinct([
      for c in github_repository_ruleset.default_branch["app"].rules[0].required_status_checks[0].required_check : c.integration_id
    ])) == jsonencode([15368])
    error_message = "Required checks count only when GitHub Actions reports them."
  }
}

run "open_tags_warn" {
  command = plan
  variables {
    github = merge(run.acme.github, {
      release_tags_unguarded = true
      repos                  = { for n, r in run.acme.github.repos : n => merge(r, { tag_creation = "anyone" }) }
    })
  }
  expect_failures = [check.release_tags_guarded]

  assert {
    condition     = length(github_repository_ruleset.tag_owners) == 0 && !github_repository_ruleset.tags["app"].rules[0].creation
    error_message = "With restrict_creation: false, anyone with write access creates release tags."
  }
}

run "soc2_enforced_needs_two_factor" {
  command = plan
  variables {
    github = merge(run.acme.github, { soc2_enforced = true, release_tags_unguarded = false })
  }
  override_data {
    target = data.github_organization.this
    values = { two_factor_requirement_enabled = false }
  }
  expect_failures = [data.github_organization.this]
}

run "enterprise_github" {
  command = plan
  variables {
    github = merge(run.acme.github, { plan = "enterprise", release_tags_unguarded = false })
  }

  assert {
    condition     = alltrue([for e in github_repository_environment.this : !e.can_admins_bypass])
    error_message = "Where GitHub has the switch, admins can't bypass an environment's deploy rules."
  }
}

# A private repo (app) and a public one (sdk), moving from GitHub Free to Team.
run "moving" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../config/tests/fixtures/moving-from-free.yaml"
  }
}

run "moving_on_free" {
  variables {
    github = merge(run.moving.github, { plan = "free", moving_from_free = false, release_tags_unguarded = false })
  }

  assert {
    condition     = jsonencode(keys(github_repository_ruleset.pull_requests)) == jsonencode(["sdk"]) && jsonencode(keys(github_repository_ruleset.tags)) == jsonencode(["sdk"])
    error_message = "On Free, GitHub enforces rules in the public repo only."
  }
}

run "moving_on_team" {
  variables {
    github = merge(run.moving.github, { release_tags_unguarded = false })
  }

  # AWS trusts main and release tags until the move is done, and the plan says so.
  expect_failures = [check.moved_from_free]

  assert {
    condition     = jsonencode(keys(github_repository_ruleset.pull_requests)) == jsonencode(["app", "sdk"]) && jsonencode(keys(github_repository_ruleset.tags)) == jsonencode(["app", "sdk"])
    error_message = "On Team, every repo is protected, private ones too. The public one keeps the rules it had, so the move destroys nothing."
  }
  assert {
    condition     = github_repository_environment.this["sdk/release"].can_admins_bypass == false && github_repository_environment.this["app/infra"].can_admins_bypass == true
    error_message = "On Team, GitHub has the admin bypass switch in public repos only."
  }
}

# Adding required checks to a public repo that had none.
run "public_repo_gets_checks" {
  variables {
    github = merge(run.moving.github, {
      moving_from_free       = false
      release_tags_unguarded = false
      repos                  = merge(run.moving.github.repos, { sdk = merge(run.moving.github.repos["sdk"], { required_checks = ["test"] }) })
    })
  }

  assert {
    condition     = jsonencode(keys(github_repository_ruleset.default_branch)) == jsonencode(["app", "sdk"]) && jsonencode(keys(github_repository_ruleset.pull_requests)) == jsonencode(["app", "sdk"])
    error_message = "The checks go in a ruleset of their own next to the repo's other rules, so nothing is replaced."
  }
}

# A release app that is installed only on the repo it releases.
run "auto_release" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../config/tests/fixtures/auto-release.yaml"
  }
}

run "release_app_tags_only_where_it_releases" {
  variables {
    github = merge(run.auto_release.github, { plan = "team", release_tags_unguarded = false })
  }

  assert {
    condition     = jsonencode({ for n, r in github_repository_ruleset.tags : n => [for a in r.bypass_actors : tostring(a.actor_id)] }) == jsonencode({ app = [], docs = [], workflows = ["12345"] })
    error_message = "The release app gets past the tag rules only in the repo it releases: GitHub refuses an app that isn't installed on the repo."
  }
  assert {
    condition     = alltrue([for r in github_repository_ruleset.tags : r.rules[0].creation && r.rules[0].update && r.rules[0].deletion])
    error_message = "Every repo's release tags are protected, also where no app may make one."
  }
}
