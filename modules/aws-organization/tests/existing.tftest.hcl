# With existing_setup, an organization keeps what it has on, and its accounts
# stay out of Jumpstart's guardrails. Run from modules/aws-organization:
# terraform test

mock_provider "aws" {}
mock_provider "time" {}

override_data {
  target = data.aws_organizations_organization.current
  values = {
    accounts                      = []
    aws_service_access_principals = ["controltower.amazonaws.com", "sso.amazonaws.com"]
    enabled_policy_types          = ["TAG_POLICY"]
  }
}
override_resource {
  target          = aws_organizations_organization.this
  override_during = plan
  values          = { roots = [{ id = "r-abcd", arn = "", name = "Root", policy_types = [] }] }
}
override_resource {
  target          = aws_organizations_organizational_unit.jumpstart
  override_during = plan
  values          = { id = "ou-abcd-12345678" }
}

run "config" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../config/tests/fixtures/existing-setup.yaml"
  }
}

run "keeps_what_is_on" {
  command = plan
  variables {
    aws = run.config.aws
    ci  = run.config.ci
  }

  assert {
    condition     = contains(aws_organizations_organization.this.aws_service_access_principals, "controltower.amazonaws.com") && contains(aws_organizations_organization.this.aws_service_access_principals, "guardduty.amazonaws.com")
    error_message = "Services with trusted access keep it, next to the ones Jumpstart needs."
  }
  assert {
    condition     = length(setsubtract(["TAG_POLICY", "SERVICE_CONTROL_POLICY"], aws_organizations_organization.this.enabled_policy_types)) == 0
    error_message = "Policy types stay on. Turning one off detaches every policy of that type."
  }
  assert {
    condition     = aws_organizations_policy_attachment.baseline.target_id == "ou-abcd-12345678" && alltrue([for ou in aws_organizations_organizational_unit.top : ou.parent_id == "ou-abcd-12345678"])
    error_message = "Jumpstart's units and guardrails sit in a unit of their own, away from the accounts that were there."
  }
}

run "new_client" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }
}

run "new_client_starts_at_the_root" {
  command = plan
  variables {
    aws = run.new_client.aws
    ci  = run.new_client.ci
  }

  assert {
    condition     = length(aws_organizations_organizational_unit.jumpstart) == 0 && aws_organizations_policy_attachment.baseline.target_id == "r-abcd" && !contains(aws_organizations_organization.this.aws_service_access_principals, "controltower.amazonaws.com")
    error_message = "A new client's guardrails cover the whole organization, and only what Jumpstart uses is on."
  }
}
