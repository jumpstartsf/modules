# From a client's jumpstart.yaml to what lands in Google, with the providers
# mocked. Plan only: users can't be destroyed, so an apply couldn't clean up.
# Run from modules/gws-identity:  terraform test

mock_provider "googleworkspace" {}
mock_provider "random" {}

run "acme" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }
}

run "acme_google" {
  command = plan
  variables {
    google = run.acme.google
  }

  assert {
    condition     = jsonencode([for email, u in googleworkspace_user.this : email if u.suspended]) == jsonencode(["old@acme.com"])
    error_message = "Someone who left keeps their account, suspended."
  }
  assert {
    condition     = !contains(flatten([for g in googleworkspace_group_members.this : [for m in g.members : m.email]]), "old@acme.com")
    error_message = "Someone who left is in no group."
  }
  assert {
    condition     = contains([for m in googleworkspace_group_members.this["aws-dev-developer"].members : m.email], "ana@acme.com")
    error_message = "Engineers are developers in dev."
  }
  assert {
    condition     = !contains(keys(googleworkspace_group_members.this), "aws-prod-admin")
    error_message = "A lapsed grant leaves nobody holding prod admin."
  }
  assert {
    condition     = alltrue([for s in googleworkspace_group_settings.this : !s.allow_external_members && s.who_can_join == "INVITED_CAN_JOIN"])
    error_message = "Nobody joins a group by themselves or from outside the domain."
  }
}
