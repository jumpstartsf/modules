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
    condition     = alltrue([for u in googleworkspace_user.this : u.hash_function == "SHA-1" && u.change_password_at_next_login])
    error_message = "A new account has no password anyone knows, and the state holds none."
  }
  assert {
    condition     = contains([for m in googleworkspace_group_members.this["aws-dev-developer"].members : m.email], "ana@acme.com")
    error_message = "Engineers are developers in dev."
  }
  assert {
    condition     = length(googleworkspace_group_members.this["aws-prod-admin"].members) == 0
    error_message = "A lapsed grant leaves nobody holding prod admin, and whoever is added by hand is removed."
  }
  assert {
    condition     = alltrue([for s in googleworkspace_group_settings.this : !s.allow_external_members && s.who_can_join == "INVITED_CAN_JOIN"])
    error_message = "Nobody joins a group by themselves or from outside the domain."
  }
}

run "admin" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../config/tests/fixtures/siem.yaml"
  }
}

# A pull request can't look up a Google admin role that nobody held before.
run "new_admin_role_without_google" {
  command = plan
  variables {
    google      = run.admin.google
    read_google = false
  }

  assert {
    condition     = length(googleworkspace_role_assignment.admin) > 0 && alltrue([for a in googleworkspace_role_assignment.admin : a.role_id == "looked up by the apply"]) && length(data.googleworkspace_role.admin) == 0
    error_message = "The plan still shows who gets the role."
  }
}
