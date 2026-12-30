# The receiving side of monitoring: one account that watches many
# organizations. Jumpstart uses it to watch its clients (docs/monitoring.md); a
# client doesn't need it.
#
#   aws-security-monitoring-sink          shared metrics, logs and traces, one
#                                         sink per region
#   aws-security-monitoring-bus           alerts from clients
#   aws-security-monitoring-alerts-rule   picks the alerts that need a person
#   aws-security-monitoring-alerts-sfn    writes each page as a readable email
#   aws-security-monitoring-alerts-sns    pages monitoring_hub.alert_emails
#   aws-security-monitoring-reader-role   the only role clients let in
#
# With monitoring_hub.console on, for Jumpstart's monitoring API:
#   aws-security-monitoring-console-role  signs in without a stored key
#   aws-security-monitoring-console-rule  forwards every client event
#   aws-security-monitoring-console-sns   to the API
#   aws-security-monitoring-github-kms    signs as a GitHub App for the API
#
# Only the organizations in monitoring_hub.clients can connect.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  # With no clients, nothing can connect.
  has_clients = length(var.hub.org_ids) > 0
  # Identity Center adds a suffix to role names, so match them by pattern.
  console = try(var.hub.console, null)
  reader_patterns = concat(
    [for ps in var.hub.reader_permission_sets : "arn:aws:iam::${local.account_id}:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_${ps}_*"],
    var.hub.readers,
    local.console == null ? [] : ["arn:aws:iam::${local.account_id}:role/${var.hub.console_role}"],
  )
  reader_accounts = sort(distinct([for r in local.reader_patterns : split(":", r)[4]]))
}

# ---- OAM sink ------------------------------------------------------------------

# One sink per region, through the provider's per-resource region.
resource "aws_oam_sink" "this" {
  for_each = toset(var.hub.regions)
  region   = each.key
  name     = var.hub.sink
  tags     = var.tags
}

resource "aws_oam_sink_policy" "this" {
  for_each        = local.has_clients ? toset(var.hub.regions) : toset([])
  region          = each.key
  sink_identifier = aws_oam_sink.this[each.key].arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = ["oam:CreateLink", "oam:UpdateLink"]
      Resource  = "*"
      Condition = {
        StringEquals                = { "aws:PrincipalOrgID" = var.hub.org_ids }
        "ForAllValues:StringEquals" = { "oam:ResourceTypes" = var.hub.share }
      }
    }]
  })
}

# ---- Alert bus -----------------------------------------------------------------

resource "aws_cloudwatch_event_bus" "this" {
  name = var.hub.bus
  tags = var.tags
}

resource "aws_cloudwatch_event_bus_policy" "this" {
  count          = local.has_clients ? 1 : 0
  event_bus_name = aws_cloudwatch_event_bus.this.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "ClientOrgs"
      Effect    = "Allow"
      Principal = "*"
      Action    = "events:PutEvents"
      Resource  = aws_cloudwatch_event_bus.this.arn
      Condition = { StringEquals = { "aws:PrincipalOrgID" = var.hub.org_ids } }
    }]
  })
}

# EventBridge needs a customer-managed key to publish to an encrypted topic (the
# console's).
resource "aws_kms_key" "alerts" {
  description         = "Encrypts ${var.hub.alerts_topic}."
  enable_key_rotation = true
  tags                = var.tags
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "Account"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "EventBridge"
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = ["kms:Decrypt", "kms:GenerateDataKey"]
        Resource  = "*"
        Condition = { StringEquals = { "aws:SourceAccount" = local.account_id } }
      },
    ]
  })
}

resource "aws_sns_topic" "alerts" {
  name              = var.hub.alerts_topic
  display_name      = "AWS alerts"
  kms_master_key_id = aws_kms_key.alerts.arn
  tags              = var.tags
}

resource "aws_sns_topic_policy" "alerts" {
  arn = aws_sns_topic.alerts.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
      Action    = "sns:Publish"
      Resource  = aws_sns_topic.alerts.arn
      # Only the workflow. Named this way, a role that was just made works too.
      Condition = { ArnEquals = { "aws:PrincipalArn" = module.alert_emails.role_arn } }
    }]
  })

  # The rule used to publish here itself, so it switches to the workflow first.
  depends_on = [aws_cloudwatch_event_target.alerts]
}

# Writes the subject and the text of each page.
module "alert_emails" {
  source        = "../aws-alert-emails"
  emails        = var.hub.email_workflow
  topic_arn     = aws_sns_topic.alerts.arn
  kms_key_arn   = aws_kms_key.alerts.arn
  account_names = var.account_names
  tags          = var.tags
}

# Each address confirms once by email.
resource "aws_sns_topic_subscription" "alerts" {
  for_each  = toset(try(var.hub.alert_emails, []))
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = each.value
}

# Everything clients send lands on the bus; only these page a person.
resource "aws_cloudwatch_event_rule" "alerts" {
  name           = var.hub.alerts_rule
  description    = "Pages on client alarms, GuardDuty findings of severity 7 or more, Health issues, critical SIEM alerts and root sign-ins."
  event_bus_name = aws_cloudwatch_event_bus.this.name
  tags           = var.tags
  event_pattern = jsonencode({
    "$or" = concat([
      {
        source        = [var.hub.events.alarms.source]
        "detail-type" = [var.hub.events.alarms.detail_type]
        detail        = { state = { value = ["ALARM"] } }
      },
      {
        source        = [var.hub.events.guardduty.source]
        "detail-type" = [var.hub.events.guardduty.detail_type]
        detail        = { severity = [{ numeric = [">=", 7] }] }
      },
      {
        source        = [var.hub.events.health.source]
        "detail-type" = [var.hub.events.health.detail_type]
        detail        = { eventTypeCategory = ["issue"] }
      },
      ], try(var.hub.events.siem, null) == null ? [] : [{
        source        = [var.hub.events.siem.source]
        "detail-type" = [var.hub.events.siem.detail_type]
        detail        = { severity = ["critical"], status = ["open"] }
        }], try(var.hub.events.root, null) == null ? [] : [{
        source = [var.hub.events.root.source]
        detail = { eventName = ["ConsoleLogin"], userIdentity = { type = ["Root"] }, responseElements = { ConsoleLogin = ["Success"] } }
    }])
  })
}

resource "aws_cloudwatch_event_target" "alerts" {
  rule           = aws_cloudwatch_event_rule.alerts.name
  event_bus_name = aws_cloudwatch_event_bus.this.name
  target_id      = "page"
  arn            = module.alert_emails.target.arn
  role_arn       = module.alert_emails.target.role_arn
}

# ---- Reader role ---------------------------------------------------------------
# Clients trust this role by ARN, so its name must not change.

resource "aws_iam_role" "reader" {
  name                 = var.hub.reader_role
  description          = "Jumpstart reads client accounts through their monitor roles, with each client's external ID."
  max_session_duration = 3600
  tags                 = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = [for a in local.reader_accounts : "arn:aws:iam::${a}:root"] }
      Action    = "sts:AssumeRole"
      # Only these roles in those accounts.
      Condition = { ArnLike = { "aws:PrincipalArn" = local.reader_patterns } }
    }]
  })

  lifecycle {
    # Recreating it would cut off every client.
    prevent_destroy = true
  }
}

resource "aws_iam_role_policy" "reader" {
  name = "read"
  role = aws_iam_role.reader.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "AssumeClientMonitorRoles"
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = [for r in var.hub.client_roles : "arn:aws:iam::*:role/${r}"]
      },
      {
        # What clients share with this account.
        Sid    = "ReadSharedTelemetry"
        Effect = "Allow"
        Action = [
          "cloudwatch:Describe*", "cloudwatch:Get*", "cloudwatch:List*",
          "logs:Describe*", "logs:FilterLogEvents", "logs:GetLogEvents", "logs:GetLogRecord",
          "logs:GetQueryResults", "logs:StartQuery", "logs:StopQuery",
          "xray:BatchGet*", "xray:Get*",
          "oam:GetSink", "oam:ListAttachedLinks", "oam:ListSinks",
        ]
        Resource = "*"
      },
    ]
  })
}

# ---- Console -------------------------------------------------------------------
# Jumpstart's monitoring API signs in with tokens it issues itself, so no AWS
# key is stored.

resource "aws_iam_openid_connect_provider" "console" {
  count          = local.console == null ? 0 : 1
  url            = local.console.issuer
  client_id_list = [local.console.audience]
  tags           = var.tags
}

resource "aws_iam_role" "console" {
  count                = local.console == null ? 0 : 1
  name                 = var.hub.console_role
  description          = "Jumpstart's console signs in with its OIDC token; it may only assume the reader role, and clients' roles for the SIEM search and for pull requests."
  max_session_duration = 3600
  tags                 = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = aws_iam_openid_connect_provider.console[0].arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${trimprefix(local.console.issuer, "https://")}:aud" = local.console.audience
          "${trimprefix(local.console.issuer, "https://")}:sub" = "console"
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "console" {
  count = local.console == null ? 0 : 1
  name  = "assume-reader"
  role  = aws_iam_role.console[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "sts:AssumeRole"
      Resource = concat([aws_iam_role.reader.arn], [for r in [try(var.hub.siem_search_role, null), try(var.hub.pull_request_role, null)] : "arn:aws:iam::*:role/${r}" if r != null])
    }]
  })
}

# The key of the GitHub App that the API opens pull requests with. The API asks
# KMS to sign and never sees the key, so nobody can copy it from there. The app's
# key is imported by hand, never through Terraform, whose state would keep it.
# A KMS key takes one key ever, so each new one gets a KMS key of its own.
locals {
  github_keys = toset([for n in [tostring(try(local.console.github_key, 0))] : n if n != "0"])
}

resource "aws_kms_external_key" "github" {
  for_each    = local.github_keys
  description = "Signs as the GitHub App that Jumpstart's API opens pull requests with."
  key_spec    = "RSA_2048"
  key_usage   = "SIGN_VERIFY"
  tags        = var.tags
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "Account"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "OnlyTheApiSigns"
        Effect    = "Deny"
        Principal = "*"
        Action    = "kms:Sign"
        Resource  = "*"
        Condition = { StringNotEquals = { "aws:PrincipalArn" = aws_iam_role.console[0].arn } }
      },
    ]
  })
}

resource "aws_kms_alias" "github" {
  count         = length(local.github_keys)
  name          = var.hub.github_key
  target_key_id = one(values(aws_kms_external_key.github)[*].id)
}

resource "aws_iam_role_policy" "console_github" {
  count = length(local.github_keys)
  name  = "sign-as-github-app"
  role  = aws_iam_role.console[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "kms:Sign"
      Resource  = values(aws_kms_external_key.github)[*].arn
      Condition = { StringEquals = { "kms:SigningAlgorithm" = "RSASSA_PKCS1_V1_5_SHA_256" } }
    }]
  })
}

# Every client event, so the API also sees alarms clear.
resource "aws_sns_topic" "console" {
  count             = try(local.console.ingest_url, null) == null ? 0 : 1
  name              = var.hub.console_topic
  kms_master_key_id = aws_kms_key.alerts.arn
  tags              = var.tags
}

resource "aws_cloudwatch_event_rule" "console" {
  count          = try(local.console.ingest_url, null) == null ? 0 : 1
  name           = var.hub.console_rule
  description    = "Sends every client alarm change, GuardDuty finding, Health event, SIEM alert and root sign-in to Jumpstart's console."
  event_bus_name = aws_cloudwatch_event_bus.this.name
  tags           = var.tags
  event_pattern = jsonencode({
    source = sort(distinct([for e in values(var.hub.events) : e.source]))
  })
}

resource "aws_sns_topic_policy" "console" {
  count = try(local.console.ingest_url, null) == null ? 0 : 1
  arn   = aws_sns_topic.console[0].arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sns:Publish"
      Resource  = aws_sns_topic.console[0].arn
      Condition = { ArnEquals = { "aws:SourceArn" = aws_cloudwatch_event_rule.console[0].arn } }
    }]
  })
}

resource "aws_cloudwatch_event_target" "console" {
  count          = try(local.console.ingest_url, null) == null ? 0 : 1
  rule           = aws_cloudwatch_event_rule.console[0].name
  event_bus_name = aws_cloudwatch_event_bus.this.name
  target_id      = "console"
  arn            = aws_sns_topic.console[0].arn
}

# The API confirms the subscription itself.
resource "aws_sns_topic_subscription" "console" {
  count                  = try(local.console.ingest_url, null) == null ? 0 : 1
  topic_arn              = aws_sns_topic.console[0].arn
  protocol               = "https"
  endpoint               = local.console.ingest_url
  raw_message_delivery   = false
  endpoint_auto_confirms = true
}
