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
  values = {
    roots                = [{ id = "r-abcd", arn = "", name = "Root", policy_types = [] }]
    master_account_id    = "111111111111"
    master_account_email = "aws@test.example"
  }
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
    condition     = length(aws_cloudwatch_event_rule.monitoring_mgmt) == 0 && length(aws_iam_role.monitoring_mgmt_events) == 0
    error_message = "Without monitoring, nothing is forwarded."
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
    condition = alltrue([for t in aws_cloudformation_stack_set.ci : jsondecode(t.template_body).Resources.ApplyRole.Properties.AssumeRolePolicyDocument.Statement[0].Condition.StringLike["token.actions.githubusercontent.com:job_workflow_ref"] == [
      "jumpstartsf/reusable-workflows/.github/workflows/terraform-apply.yml@refs/tags/v*",
    ]]) && length(aws_cloudformation_stack_set.ci) > 0
    error_message = "With strict, only the apply workflow can use an apply role."
  }
  assert {
    condition = alltrue([for t in aws_cloudformation_stack_set.ci : length(setsubtract(
      ["s3:GetObject", "dynamodb:Query", "logs:FilterLogEvents", "secretsmanager:GetSecretValue"],
      flatten([for p in jsondecode(t.template_body).Resources.PlanRole.Properties.Policies : [for s in p.PolicyDocument.Statement : s.Action if s.Effect == "Deny" && try(s.Resource, "") == "*"]]),
    )) == 0])
    error_message = "A plan reads settings, not data."
  }
  assert {
    condition     = contains(flatten([for s in jsondecode(aws_organizations_policy.protected["prod"].content).Statement : try(s.Condition.ArnNotLike["aws:PrincipalArn"], [])]), "arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_aws-prod-data-ps_*")
    error_message = "A grant to read data works in production."
  }
  assert {
    condition     = length(aws_organizations_organizational_unit.jumpstart) == 0 && aws_organizations_policy_attachment.baseline.target_id == "r-abcd" && !contains(aws_organizations_organization.this.aws_service_access_principals, "controltower.amazonaws.com")
    error_message = "A new client's guardrails cover the whole organization, and only what Jumpstart uses is on."
  }
  assert {
    condition = jsondecode(aws_cloudwatch_event_rule.monitoring_mgmt[0].event_pattern) == {
      source        = ["aws.cloudwatch", "aws.health"]
      "detail-type" = ["AWS Health Event", "CloudWatch Alarm State Change"]
    } && aws_cloudwatch_event_target.monitoring_mgmt[0].arn == run.new_client.aws.monitoring.event_bus_arn
    error_message = "The management account's own alarms and Health events reach Jumpstart, without the findings the security account sends."
  }
}

# Production and staging run in accounts the client already had. Production has
# guardrails on.
run "friendly_config" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../config/tests/fixtures/friendly-sign-in.yaml"
  }
}

run "friendly_sign_in_reaches_production" {
  command = plan
  variables {
    aws = run.friendly_config.aws
    ci  = run.friendly_config.ci
  }
  assert {
    condition = toset(flatten([for s in jsondecode(aws_organizations_policy.protected["prod"].content).Statement : try(s.Condition.ArnNotLike["aws:PrincipalArn"], [])])) == toset([
      for n in ["aws-prod-readonly-ps", "aws-prod-data-ps", "aws-prod-admin-ps", "Prod-View-Settings", "Prod-View-Data", "Prod-Temporary-Admin"] :
      "arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_${n}_*"
    ])
    error_message = "Only production's own permission sets act there, under either name."
  }
}

run "accounts" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../config/tests/fixtures/existing-account.yaml"
  }
}

run "takes_over_accounts_as_they_are" {
  command = plan
  variables {
    aws = run.accounts.aws
    ci  = run.accounts.ci
  }
  override_data {
    target = data.aws_organizations_organization.current
    values = {
      master_account_id             = "999999999999"
      aws_service_access_principals = []
      enabled_policy_types          = []
      accounts = [
        { id = "999999999999", arn = "", name = "Main", email = "aws@oldco.example", status = "ACTIVE", joined_method = "", joined_timestamp = "" },
        { id = "111122223333", arn = "", name = "Production", email = "prod@oldco.example", status = "ACTIVE", joined_method = "", joined_timestamp = "" },
        { id = "444455556666", arn = "", name = "Staging", email = "staging@oldco.example", status = "ACTIVE", joined_method = "", joined_timestamp = "" },
      ]
    }
  }
  # Jumpstart says so while staging has no guardrails.
  expect_failures = [check.adopted_guardrails]

  assert {
    condition     = output.adopted_accounts == { "prod-workloads" = "111122223333", "staging-workloads" = "444455556666" } && !contains(keys(aws_organizations_account.this), "prod-workloads") && contains(keys(aws_organizations_account.this), "dev-workloads")
    error_message = "The accounts are imported, not made again."
  }
  assert {
    condition     = aws_organizations_account.adopted["prod-workloads"].name == "Production" && aws_organizations_account.adopted["prod-workloads"].email == "prod@oldco.example"
    error_message = "An account keeps its name and email. Changing either replaces it."
  }
  assert {
    condition     = contains(keys(aws_organizations_organizational_unit.child), "Adopted/Prod") && !contains(keys(aws_organizations_organizational_unit.child), "Adopted/Staging") && keys(aws_organizations_policy_attachment.protected) == ["prod"]
    error_message = "Only the account with guardrails gets a unit, and production's own guardrails with it."
  }
  assert {
    condition     = alltrue([for s in aws_cloudformation_stack_set.adopted : !s.auto_deployment[0].enabled]) && alltrue([for i in aws_cloudformation_stack_set_instance.adopted : i.deployment_targets[0].account_filter_type == "INTERSECTION" && i.deployment_targets[0].organizational_unit_ids == toset(["r-abcd"])])
    error_message = "Each StackSet reaches one account, never the others or new ones."
  }
  assert {
    condition     = contains(keys(jsondecode(aws_cloudformation_stack_set.adopted["prod-workloads"].template_body).Resources), "GitHubOidc") && !contains(keys(jsondecode(aws_cloudformation_stack_set.adopted["staging-workloads"].template_body).Resources), "GitHubOidc") && strcontains(aws_cloudformation_stack_set.adopted["staging-workloads"].template_body, ":oidc-provider/token.actions.githubusercontent.com")
    error_message = "With github_oidc: true, the roles trust the identity provider that was there."
  }
  assert {
    condition = alltrue([for t in aws_cloudformation_stack_set.adopted : jsondecode(t.template_body).Resources.PlanRole.Properties.AssumeRolePolicyDocument.Statement[0].Condition.StringLike["token.actions.githubusercontent.com:job_workflow_ref"] == [
      "jumpstartsf/reusable-workflows/.github/workflows/terraform-plan.yml@refs/tags/v*",
      "jumpstartsf/reusable-workflows/.github/workflows/drift-report.yml@refs/tags/v*",
    ]]) && !strcontains(jsonencode(jsondecode(aws_cloudformation_stack_set.adopted["prod-workloads"].template_body).Resources.ApplyRole), "job_workflow_ref")
    error_message = "Only the plan and drift workflows can use a plan role."
  }
}

run "an_account_must_be_in_the_organization" {
  command = plan
  variables {
    aws = run.accounts.aws
    ci  = run.accounts.ci
  }
  expect_failures = [aws_organizations_account.adopted, check.adopted_guardrails]
}
