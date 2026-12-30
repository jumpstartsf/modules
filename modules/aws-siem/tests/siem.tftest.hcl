# Who may do what. The functions' own logic is tested in test/ (node --test).

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "222222222222" }
  }
  mock_data "aws_region" {
    defaults = { region = "us-west-2" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::222222222222:role/mock-role" }
  }
  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:us-west-2:222222222222:function:mock" }
  }
  mock_resource "aws_dynamodb_table" {
    defaults = { arn = "arn:aws:dynamodb:us-west-2:222222222222:table/mock" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-west-2:222222222222:rule/mock" }
  }
}

variables {
  archive_bucket = { id = "aws-security-archive-logs-222222222222-s3", arn = "arn:aws:s3:::aws-security-archive-logs-222222222222-s3" }
  github_access = {
    role      = "arn:aws:iam::111111111111:role/aws-mgmt-github-access-siem-role"
    functions = { read_security = "arn:aws:lambda:us-west-2:111111111111:function:aws-mgmt-github-access-read-security-fn:live", set_webhook = "arn:aws:lambda:us-west-2:111111111111:function:aws-mgmt-github-access-set-webhook-fn:live" }
  }
  siem = {
    name       = "aws-security-siem"
    table      = "aws-security-siem-activity-ddb"
    prefix     = "siem/"
    parameters = "/jumpstart/siem"
    keep_days  = 365
    event      = { source = "jumpstart.siem", detail_type = "Jumpstart SIEM Alert" }
    search = {
      role              = "aws-security-jumpstart-siem-search-role"
      trusted_principal = "arn:aws:iam::999999999999:role/aws-security-monitoring-console-role"
      external_id       = "jumpstart-test-0001"
    }
    expected = { client = "Test" }
  }
}

run "least_privilege" {
  command = apply

  assert {
    condition = (
      !strcontains(aws_iam_role_policy.this["collect"].policy, "parameter/jumpstart/siem/github\"")
      && [for s in jsondecode(aws_iam_role_policy.this["collect"].policy).Statement : s.Resource if s.Action == ["sts:AssumeRole"]] == [[var.github_access.role]]
      && [for s in jsondecode(aws_iam_role_policy.this["collect"].policy).Statement : s.Resource if s.Action == ["ssm:PutParameter"]] == [["arn:aws:ssm:us-west-2:222222222222:parameter/jumpstart/siem/github-webhook"]]
    )
    error_message = "The collector holds no GitHub key: it may only call the GitHub access app's role, and store the webhook's secret."
  }
  assert {
    condition     = !contains(keys(aws_lambda_function.webhook.environment[0].variables), "GITHUB_ACCESS") && !strcontains(aws_iam_role_policy.this["webhook"].policy, "sts:")
    error_message = "The function on the public URL can't reach the GitHub access app."
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.this["webhook"].policy).Statement[2].Resource == [
      "arn:aws:ssm:us-west-2:222222222222:parameter/jumpstart/siem/github-webhook",
    ] && !strcontains(aws_iam_role_policy.this["webhook"].policy, "GetObject") && !strcontains(aws_iam_role_policy.this["webhook"].policy, "dynamodb")
    error_message = "The function on the public URL reads the webhook secret and nothing else."
  }
  assert {
    condition     = alltrue([for p in aws_iam_role_policy.this : !strcontains(p.policy, "Delete") && !strcontains(p.policy, "Retention") && !strcontains(p.policy, "\"*\"")])
    error_message = "No function may delete what it wrote, shorten a lock, or act on everything."
  }
  assert {
    condition     = !strcontains(aws_iam_role_policy.this["search"].policy, "ssm:") && !strcontains(aws_iam_role_policy.this["search"].policy, "s3:GetObject")
    error_message = "Person search reads its own table, not credentials or raw logs."
  }
  assert {
    condition = (
      length(jsondecode(aws_iam_role_policy.app.policy).Statement) == 1
      && jsondecode(aws_iam_role_policy.app.policy).Statement[0].Action == "lambda:InvokeFunction"
      && jsondecode(aws_iam_role.app.assume_role_policy).Statement[0].Condition.StringEquals["sts:ExternalId"] == "jumpstart-test-0001"
    )
    error_message = "Jumpstart's app may call the search function, with this client's external ID, and nothing else."
  }
  assert {
    condition     = aws_iam_role.app.tags["jumpstart:external-access"] == "true"
    error_message = "The data perimeter lets Jumpstart's app reach this role."
  }
}
