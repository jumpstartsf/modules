# With existing_setup, an org keeps its settings, repo details and access. Run
# from modules/gh-org:  terraform test

mock_provider "github" {
  mock_data "github_repository" {
    defaults = {
      repo_id = 9, visibility = "private", topics = ["product"], has_wiki = true, has_projects = true, has_issues = true
    }
  }
}

override_data {
  target = data.github_organization.this
  values = {
    two_factor_requirement_enabled          = true, default_repository_permission = "write"
    members_can_create_private_repositories = true, members_can_create_public_repositories = true
    users                                   = [{ login = "Raj", role = "ADMIN" }, { login = "someone", role = "MEMBER" }]
  }
}

run "config" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../config/tests/fixtures/existing-setup.yaml"
  }
}

run "keeps_what_was_there" {
  command = plan
  variables {
    github      = run.config.github
    account_ids = {}
  }
  expect_failures = [check.release_tags_guarded]

  assert {
    condition     = length(github_organization_settings.this) == 0
    error_message = "The org's settings are left alone."
  }
  assert {
    condition     = jsonencode(github_repository.this["infra"].topics) == jsonencode(["product"]) && github_repository.this["infra"].has_wiki && github_repository.this["infra"].has_projects
    error_message = "A repo keeps its details."
  }
  assert {
    condition     = github_repository.this["monorepo"].description == "Ours"
    error_message = "What the config sets wins."
  }
  assert {
    condition     = length(github_repository_collaborators.this) == 0 && github_team_repository.this["infra/team-admin"].permission == "admin"
    error_message = "Teams are added next to the access a repo already gives, never in its place."
  }
  assert {
    condition     = jsonencode(github_organization_ruleset.default_branch[0].conditions[0].repository_name[0].include) == jsonencode(["infra", "monorepo"])
    error_message = "Branch rules cover only the repos in the config."
  }
  assert {
    condition     = jsonencode(output.existing.members) == jsonencode({ raj = "oldco:raj" }) && jsonencode(keys(output.existing.repos)) == jsonencode(["infra", "monorepo"])
    error_message = "The stack imports the people and repos that were there, and only those in the config."
  }
}

run "org_settings_change_only_what_they_name" {
  command = plan
  variables {
    github      = merge(run.config.github, { manage_org_settings = true, org_settings = merge(run.config.github.org_settings, { base_permission = "read" }) })
    account_ids = {}
  }
  expect_failures = [check.release_tags_guarded]

  assert {
    condition     = github_organization_settings.this[0].default_repository_permission == "read" && github_organization_settings.this[0].members_can_create_public_repositories
    error_message = "Setting one org setting leaves the others as they are."
  }
  assert {
    condition     = output.existing.org_settings["0"] == "oldco"
    error_message = "The stack imports the org's settings, so the plan shows what they were."
  }
}
