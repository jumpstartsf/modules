# With existing_setup, a person's Google profile stays as it is. Run from
# modules/gws-identity:  terraform test

mock_provider "googleworkspace" {}
mock_provider "random" {}

override_data {
  target = data.googleworkspace_users.existing[0]
  values = {
    users = [
      { primary_email = "Raj@oldco.example", custom_schemas = [{ schema_name = "HRIS", schema_values = { start = "\"2021-04-01\"" } }] },
      { primary_email = "someone@oldco.example", custom_schemas = [] },
    ]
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

run "keeps_profiles" {
  command = plan
  variables {
    google = run.config.google
  }

  assert {
    condition     = jsonencode(output.existing_users) == jsonencode({ "raj@oldco.example" = "Raj@oldco.example" })
    error_message = "The stack imports the people in the config who already have an account, and nobody else."
  }
  assert {
    condition     = jsonencode([for s in googleworkspace_user.this["raj@oldco.example"].custom_schemas : s.schema_name]) == jsonencode(["HRIS", "jumpstart"])
    error_message = "What other tools keep in a profile stays, next to the GitHub username."
  }
  assert {
    condition     = alltrue([for g in googleworkspace_group_members.this : length(g.members) > 0])
    error_message = "A group that nobody in the config is in keeps the members it has."
  }
}

# A pull request can't sign in to Google.
run "without_google" {
  command = plan
  variables {
    google      = run.config.google
    read_google = false
  }

  assert {
    condition     = length(data.googleworkspace_users.existing) == 0 && length(data.googleworkspace_role.admin) == 0 && length(output.existing_users) == 0
    error_message = "A plan without Google reads nothing there."
  }
}
