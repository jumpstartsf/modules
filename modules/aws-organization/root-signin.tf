# ---- Root sign-in alert (aws.root_signin_alert) --------------------------------
# Emails someone, and tells Jumpstart when monitoring is on, each time the
# management account's root user signs in. AWS records that in one of three
# regions, so the other ones pass it on to the primary region. EventBridge sees
# sign-ins only while a CloudTrail trail covers this account (aws-log-archive).

locals {
  root_signin = try(var.aws.root_signin, null)
  root_signin_pattern = local.root_signin == null ? null : jsonencode({
    source = [local.root_signin.source]
    detail = {
      eventName        = ["ConsoleLogin"]
      userIdentity     = { type = ["Root"] }
      responseElements = { ConsoleLogin = ["Success"] }
    }
  })
  root_signin_regions = local.root_signin == null ? [] : setsubtract(local.root_signin.regions, [local.root_signin.primary_region])
  root_signin_account = aws_organizations_organization.this.master_account_id
  root_signin_bus     = local.root_signin == null ? null : "arn:aws:events:${local.root_signin.primary_region}:${local.root_signin_account}:event-bus/default"
  # The account's root address, unless the config lists others.
  root_signin_emails = local.root_signin == null ? {} : (
    local.root_signin.emails == null
    ? { root = aws_organizations_organization.this.master_account_email }
    : { for e in local.root_signin.emails : e => e }
  )
}

# Its messages say who signed in, when and from where, and hold nothing secret. A
# key of its own would cost $1 a month.
#trivy:ignore:AVD-AWS-0095
resource "aws_sns_topic" "root_signin" {
  count        = local.root_signin == null ? 0 : 1
  name         = local.root_signin.topic
  display_name = "AWS root sign-in"
  tags         = var.tags
}

resource "aws_sns_topic_policy" "root_signin" {
  count = length(aws_sns_topic.root_signin)
  arn   = aws_sns_topic.root_signin[0].arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sns:Publish"
      Resource  = aws_sns_topic.root_signin[0].arn
      Condition = { ArnEquals = { "aws:SourceArn" = aws_cloudwatch_event_rule.root_signin[0].arn } }
    }]
  })
}

# Each address confirms once by email.
resource "aws_sns_topic_subscription" "root_signin" {
  for_each  = local.root_signin_emails
  topic_arn = aws_sns_topic.root_signin[0].arn
  protocol  = "email"
  endpoint  = each.value
}

resource "aws_cloudwatch_event_rule" "root_signin" {
  count         = length(aws_sns_topic.root_signin)
  name          = local.root_signin.rule
  description   = "Someone signed in as this account's root user. Managed by Jumpstart."
  event_pattern = local.root_signin_pattern
  tags          = var.tags
}

resource "aws_cloudwatch_event_target" "root_signin_email" {
  count     = length(aws_cloudwatch_event_rule.root_signin)
  rule      = aws_cloudwatch_event_rule.root_signin[0].name
  target_id = "email"
  arn       = aws_sns_topic.root_signin[0].arn

  input_transformer {
    input_paths = {
      account = "$.account"
      time    = "$.detail.eventTime"
      ip      = "$.detail.sourceIPAddress"
      mfa     = "$.detail.additionalEventData.MFAUsed"
    }
    input_template = trimspace(<<-EOT
      "Someone signed in to AWS account <account> as the root user at <time> (UTC) from <ip>. Multi-factor authentication used: <mfa>."
      "If this was you, there is nothing to do. If not, sign in as root yourself, change the password and the security keys, and check what was done in CloudTrail."
    EOT
    )
  }
}

resource "aws_cloudwatch_event_target" "root_signin_jumpstart" {
  count     = try(local.root_signin.event_bus_arn, null) == null ? 0 : 1
  rule      = aws_cloudwatch_event_rule.root_signin[0].name
  target_id = "jumpstart"
  arn       = local.root_signin.event_bus_arn
  role_arn  = aws_iam_role.root_signin[0].arn
}

# ---- The other regions ---------------------------------------------------------

resource "aws_cloudwatch_event_rule" "root_signin_region" {
  for_each      = toset(local.root_signin_regions)
  region        = each.value
  name          = local.root_signin.rule
  description   = "Passes a root sign-in on to ${local.root_signin.primary_region}. Managed by Jumpstart."
  event_pattern = local.root_signin_pattern
  tags          = var.tags
}

resource "aws_cloudwatch_event_target" "root_signin_region" {
  for_each  = aws_cloudwatch_event_rule.root_signin_region
  region    = each.key
  rule      = each.value.name
  target_id = "primary-region"
  arn       = local.root_signin_bus
  role_arn  = aws_iam_role.root_signin[0].arn
}

resource "aws_iam_role" "root_signin" {
  count       = length(aws_sns_topic.root_signin)
  name        = local.root_signin.role
  description = "EventBridge passes root sign-ins on. Managed by Jumpstart."
  tags        = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = local.root_signin_account } }
    }]
  })
}

resource "aws_iam_role_policy" "root_signin" {
  count = length(aws_iam_role.root_signin)
  name  = "put-events"
  role  = aws_iam_role.root_signin[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "events:PutEvents"
      Resource = compact([local.root_signin_bus, local.root_signin.event_bus_arn])
    }]
  })
}
