# existing_setup (docs/existing-setup.md): what a client had before Jumpstart
# stays as it is unless jumpstart.yaml sets it. Run from modules/config:
# terraform test

run "existing_setup_keeps_settings" {
  command = plan
  variables {
    config_file = "tests/fixtures/existing-setup.yaml"
  }

  assert {
    condition     = output.existing_setup && output.aws.existing && output.google.existing && output.github.existing && output.cloudflare.existing
    error_message = "Every module hears that there was something before Jumpstart."
  }
  assert {
    condition     = !anytrue([for a in output.aws.sandbox.accounts : a.active]) && output.security.guardduty == null && !output.ci.drift.unmanaged
    error_message = "No sandbox accounts, no GuardDuty over the client's own accounts, and no nightly list of what was there before."
  }
  assert {
    condition     = output.cloudflare.zone_security.ssl == null && output.cloudflare.zone_security.dnssec == null && output.cloudflare.zone_security.hsts == null && output.cloudflare.zone_security.min_tls_version == "1.2"
    error_message = "Zone settings stay as they are, except the ones the config sets."
  }
  assert {
    condition     = !output.github.manage_org_settings && output.github.org_settings.base_permission == null
    error_message = "The org's settings are left alone."
  }
  assert {
    condition     = output.github.repos["infra"].description == null && output.github.repos["infra"].visibility == null && output.github.repos["monorepo"].description == "Ours"
    error_message = "A repo keeps its details, except the ones the config sets."
  }
}

run "existing_setup_is_off_by_default" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = !output.existing_setup && output.github.manage_org_settings && output.cloudflare.zone_security.ssl == "strict"
    error_message = "A new client gets every setting."
  }
}

run "existing_setup_takes_true_or_false" {
  command = plan
  variables {
    config_file = "tests/fixtures/existing-setup-bad.yaml"
  }
  expect_failures = [output.existing_setup]
}

run "existing_account_becomes_an_environment" {
  command = plan
  variables {
    config_file = "tests/fixtures/existing-account.yaml"
  }

  assert {
    condition     = output.aws.accounts["prod-workloads"].ou == "Adopted/Prod" && output.aws.accounts["staging-workloads"].ou == "Root" && output.aws.accounts["dev-workloads"].ou == "Workloads/Dev"
    error_message = "With guardrails it moves under Adopted, without them it stays, and a new account goes under Workloads."
  }
  assert {
    condition     = output.aws.accounts["prod-workloads"].account_id == "111122223333" && output.aws.accounts["dev-workloads"].account_id == null
    error_message = "The account's ID comes from the config."
  }
  assert {
    condition     = sort(keys(output.ci.adopted)) == tolist(["prod", "staging"]) && !contains(keys(output.ci.stacksets), "prod") && contains(keys(output.ci.stacksets), "dev") && output.ci.adopted["staging"].github_oidc
    error_message = "CI's roles reach those accounts one by one, not by unit."
  }
}

run "existing_account_settings_are_checked" {
  command = plan
  variables {
    config_file = "tests/fixtures/existing-account-bad.yaml"
  }
  expect_failures = [output.environments]
}
