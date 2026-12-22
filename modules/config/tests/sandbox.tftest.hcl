# Sandbox accounts (docs/sandbox.md). Run from modules/config:  terraform test

run "one_account_per_person" {
  command = plan
  variables {
    config_file = "tests/fixtures/sandbox.yaml"
  }

  assert {
    condition     = sort([for k, a in output.aws.sandbox.accounts : k if a.active]) == tolist(["sandbox-ana-ruiz", "sandbox-big2", "sandbox-sal"])
    error_message = "People in the sandbox teams and those who opted in get an account; not those who opted out, billing, suspended people or Jumpstart's engineers."
  }
  assert {
    condition     = output.aws.sandbox.accounts["sandbox-ana-ruiz"].name == "test-sandbox-ana-ruiz" && output.aws.sandbox.accounts["sandbox-ana-ruiz"].email == "aws+test-sandbox-ana-ruiz@test.example"
    error_message = "A sandbox account is named after its owner's address, with a plus-addressed root email."
  }
  assert {
    condition     = output.aws.sandbox.accounts["sandbox-ana-ruiz"].budget.limit_usd == 75 && output.aws.sandbox.accounts["sandbox-big2"].budget.limit_usd == 200
    error_message = "A person's own budget_usd wins over the client's."
  }
  assert {
    condition     = output.aws.permission_sets["aws-sandbox-developer-ps"].boundary && output.aws.permission_sets["aws-sandbox-developer-ps"].iam_with_boundary && !contains(keys(output.aws.groups), "aws-sandbox-developer")
    error_message = "Owners are bounded developers, with no group that would reach everyone's account."
  }
  assert {
    condition     = contains(keys(output.aws.users), "sal@test.example") && !contains(keys(output.aws.users), "left@test.example")
    error_message = "Someone whose only AWS access is a sandbox still gets an Identity Center user."
  }
  assert {
    condition     = contains(output.aws.top_ous, "Sandbox") && !contains(keys(output.ci.accounts), "sandbox-ana-ruiz") && !contains(keys(output.aws.accounts), "sandbox-ana-ruiz")
    error_message = "Sandbox accounts sit in their own OU, outside CI's reach."
  }
}

run "every_scale_but_free" {
  command = plan
  variables {
    config_file = "tests/fixtures/free.yaml"
  }

  assert {
    condition     = length([for a in output.aws.sandbox.accounts : a if a.active]) == 0 && !contains(output.aws.top_ous, "Sandbox") && output.aws.sandbox.permission_set == null
    error_message = "Free has no sandbox accounts, OU or permission set."
  }
}

run "startup_has_sandboxes" {
  command = plan
  variables {
    config_file = "tests/fixtures/lean.yaml"
  }

  assert {
    condition     = output.scale.name == "startup" && output.aws.sandbox.accounts["sandbox-a"].active && output.aws.sandbox.accounts["sandbox-a"].budget.limit_usd == 50
    error_message = "Startup gives each engineer an account with a $50 budget."
  }
}

run "growth_has_sandboxes" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.scale.name == "growth" && length([for a in output.aws.sandbox.accounts : a if a.active]) == 4
    error_message = "Growth gives Acme's two engineers, ops and admin an account each."
  }
}

run "enterprise_has_sandboxes" {
  command = plan
  variables {
    config_file = "tests/fixtures/enterprise.yaml"
  }

  assert {
    condition     = output.scale.name == "enterprise" && output.aws.sandbox.accounts["sandbox-a"].active
    error_message = "Enterprise has sandbox accounts too."
  }
}

run "rejects_sandbox_name_clash" {
  command = plan
  variables {
    config_file = "tests/fixtures/sandbox-bad-name-clash.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_sandbox_budget" {
  command = plan
  variables {
    config_file = "tests/fixtures/sandbox-bad-budget.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_sandbox_value" {
  command = plan
  variables {
    config_file = "tests/fixtures/sandbox-bad-value.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_sandbox_team" {
  command = plan
  variables {
    config_file = "tests/fixtures/sandbox-bad-team.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_sandbox_env" {
  command = plan
  variables {
    config_file = "tests/fixtures/sandbox-bad-env.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_sandbox_address" {
  command = plan
  variables {
    config_file = "tests/fixtures/sandbox-bad-address.yaml"
  }
  expect_failures = [output.client]
}
