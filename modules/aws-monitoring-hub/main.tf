# Jumpstart's own monitoring hub (docs/monitoring.md), in the account named by
# monitoring_hub.account in Jumpstart's own jumpstart.yaml:
#   aws-security-monitoring-sink          one OAM sink per region in
#                                       monitoring_hub.regions; a client links
#                                       to the one in its primary region
#   aws-security-monitoring-bus           event bus clients forward alerts to,
#                                       in the primary region (rules in other
#                                       regions send to it across regions)
#   aws-security-monitoring-alerts-rule   pages on the alerts that need a person
#   aws-security-monitoring-alerts-sns    the page; monitoring_hub.alert_emails get it
#   aws-security-monitoring-reader-role   the only principal client read roles
#                                       trust; assumes them with each client's
#                                       external ID
# With monitoring_hub.console on (Jumpstart's console, jumpstartsf/console):
#   aws-security-monitoring-console-role  the console signs in here with its
#                                       own OIDC tokens (no stored AWS key)
#                                       and may only assume the reader role and
#                                       clients' SIEM search roles (docs/siem.md),
#                                       which the reader role can't
#   aws-security-monitoring-console-rule  every client event on the bus, OK
#   aws-security-monitoring-console-sns   states included, pushed to the
#                                       console's ingest URL over HTTPS; the
#                                       console checks SNS's signature
# Only orgs listed under monitoring_hub.clients can link or send events.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  # With no clients yet, the sinks and bus accept nothing.
  has_clients = length(var.hub.org_ids) > 0
  # Identity Center roles have a generated suffix and sit under a path, so
  # the trust matches them by pattern on aws:PrincipalArn.
  console = try(var.hub.console, null)
  reader_patterns = concat(
    [for ps in var.hub.reader_permission_sets : "arn:aws:iam::${local.account_id}:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_${ps}_*"],
    var.hub.readers,
    local.console == null ? [] : ["arn:aws:iam::${local.account_id}:role/${var.hub.console_role}"],
  )
  reader_accounts = sort(distinct([for r in local.reader_patterns : split(":", r)[4]]))
}

# ---- OAM sink ------------------------------------------------------------------

# OAM is regional, so each region gets its own sink. The provider's
# per-resource region (AWS provider 6) avoids one provider per region.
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

# EventBridge can't use the AWS-managed SNS key, so the topic has its own.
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
  kms_master_key_id = aws_kms_key.alerts.arn
  tags              = var.tags
}

resource "aws_sns_topic_policy" "alerts" {
  arn = aws_sns_topic.alerts.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sns:Publish"
      Resource  = aws_sns_topic.alerts.arn
      Condition = { ArnEquals = { "aws:SourceArn" = aws_cloudwatch_event_rule.alerts.arn } }
    }]
  })
}

# Each address confirms once from AWS's email; until then it gets nothing.
resource "aws_sns_topic_subscription" "alerts" {
  for_each  = toset(try(var.hub.alert_emails, []))
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = each.value
}

# Everything clients send lands on the bus; only these page a person.
resource "aws_cloudwatch_event_rule" "alerts" {
  name           = var.hub.alerts_rule
  description    = "Pages on client alarms, GuardDuty findings of severity 7 or more, Health issues, and critical SIEM alerts."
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
    }])
  })
}

resource "aws_cloudwatch_event_target" "alerts" {
  rule           = aws_cloudwatch_event_rule.alerts.name
  event_bus_name = aws_cloudwatch_event_bus.this.name
  target_id      = "page"
  arn            = aws_sns_topic.alerts.arn
}

# ---- Reader role ---------------------------------------------------------------
# Clients' read roles trust this role by ARN, so its name must not change.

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
      # Only these roles in those accounts, never anyone else there.
      Condition = { ArnLike = { "aws:PrincipalArn" = local.reader_patterns } }
    }]
  })

  lifecycle {
    # Recreating it breaks every client's trust until their StackSet reapplies.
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
        # What the clients' links share into this account.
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
# Jumpstart's console reads through the reader role like a person would. It
# proves who it is with a token it signs itself (an OIDC issuer at
# console.issuer), so no AWS key is stored anywhere.

resource "aws_iam_openid_connect_provider" "console" {
  count          = local.console == null ? 0 : 1
  url            = local.console.issuer
  client_id_list = [local.console.audience]
  tags           = var.tags
}

resource "aws_iam_role" "console" {
  count                = local.console == null ? 0 : 1
  name                 = var.hub.console_role
  description          = "Jumpstart's console signs in with its OIDC token; it may only assume the reader role and clients' SIEM search roles."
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
      Resource = concat([aws_iam_role.reader.arn], try(["arn:aws:iam::*:role/${var.hub.siem_search_role}"], []))
    }]
  })
}

# Every client event, not only the ones that page, so the console sees alarms
# clear and low findings too. SNS signs each message; the console checks the
# signature and the topic, so no shared secret is needed.
resource "aws_sns_topic" "console" {
  count             = try(local.console.ingest_url, null) == null ? 0 : 1
  name              = var.hub.console_topic
  kms_master_key_id = aws_kms_key.alerts.arn
  tags              = var.tags
}

resource "aws_cloudwatch_event_rule" "console" {
  count          = try(local.console.ingest_url, null) == null ? 0 : 1
  name           = var.hub.console_rule
  description    = "Sends every client alarm change, GuardDuty finding, Health event and SIEM alert to Jumpstart's console."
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

# The console confirms the subscription itself when SNS first calls it.
resource "aws_sns_topic_subscription" "console" {
  count                  = try(local.console.ingest_url, null) == null ? 0 : 1
  topic_arn              = aws_sns_topic.console[0].arn
  protocol               = "https"
  endpoint               = local.console.ingest_url
  raw_message_delivery   = false
  endpoint_auto_confirms = true
}
