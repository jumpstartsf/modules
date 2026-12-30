# ---- Jumpstart monitoring (docs/monitoring.md) ---------------------------------
# Lets Jumpstart watch the organization, read-only and without a stored key:
#   aws-org-jumpstart-monitor-role   every member account: metrics, alarms,
#                                    logs, traces, findings
#   OAM link                         every member account: shares metrics, logs
#                                    and traces
#   aws-org-jumpstart-alerts-rule    every member account and region: forwards
#                                    alarms, findings and Health events
#   aws-mgmt-jumpstart-monitor-role  the management account: cost, budgets and
#                                    the account list
#   aws-mgmt-jumpstart-alerts-rule   the management account, primary region:
#                                    forwards alarms and Health events
# Accounts added later are included. Turning monitoring off removes all of it.

locals {
  monitoring = try(var.aws.monitoring, null)
  monitoring_skip = local.monitoring == null ? [] : [
    for a in aws_organizations_account.this : a.id if a.id == local.monitoring.hub_account_id
  ]

  monitoring_trust = local.monitoring == null ? null : {
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = local.monitoring.trusted_principal }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "sts:ExternalId" = local.monitoring.external_id } }
    }]
  }

  # Named actions, not Get*, which would also read places secrets can sit.
  monitoring_read_actions = [
    "cloudwatch:DescribeAlarmHistory", "cloudwatch:DescribeAlarms", "cloudwatch:DescribeAlarmsForMetric",
    "cloudwatch:DescribeAnomalyDetectors", "cloudwatch:DescribeInsightRules", "cloudwatch:GetDashboard",
    "cloudwatch:GetInsightRuleReport", "cloudwatch:GetMetricData", "cloudwatch:GetMetricStatistics",
    "cloudwatch:ListDashboards", "cloudwatch:ListMetrics", "cloudwatch:ListTagsForResource",
    "logs:DescribeLogGroups", "logs:DescribeLogStreams", "logs:DescribeMetricFilters",
    "logs:DescribeQueryDefinitions", "logs:DescribeSubscriptionFilters", "logs:ListTagsForResource",
    "xray:BatchGetTraces", "xray:GetServiceGraph", "xray:GetTraceGraph", "xray:GetTraceSummaries",
    "xray:GetGroups", "xray:GetInsightSummaries",
    "cloudtrail:DescribeTrails", "cloudtrail:GetTrailStatus", "cloudtrail:LookupEvents",
    "health:DescribeAffectedEntities", "health:DescribeEventDetails", "health:DescribeEvents",
    "guardduty:GetDetector", "guardduty:GetFindings", "guardduty:ListDetectors", "guardduty:ListFindings",
    "securityhub:DescribeHub", "securityhub:GetFindings",
    "config:DescribeComplianceByConfigRule", "config:DescribeComplianceByResource",
    "config:DescribeConfigRules", "config:GetComplianceDetailsByConfigRule",
    "ecs:DescribeClusters", "ecs:DescribeServices", "ecs:DescribeTasks", "ecs:ListClusters",
    "ecs:ListServices", "ecs:ListTasks",
    "elasticloadbalancing:DescribeLoadBalancers", "elasticloadbalancing:DescribeTargetGroups",
    "elasticloadbalancing:DescribeTargetHealth",
    "rds:DescribeDBClusters", "rds:DescribeDBInstances", "rds:DescribeEvents",
    "application-autoscaling:DescribeScalingActivities",
    "tag:GetResources",
  ]
  # Log lines can hold customer data, so reading them is a switch of its own.
  monitoring_log_actions = [
    "logs:FilterLogEvents", "logs:GetLogEvents", "logs:GetLogRecord", "logs:GetQueryResults",
    "logs:StartQuery", "logs:StopQuery",
  ]

  # The other regions, and a CloudFormation-safe name for each.
  monitoring_other_regions = local.monitoring == null ? [] : [for r in try(local.monitoring.regions, [var.aws.primary_region]) : r if r != var.aws.primary_region]
  monitoring_region_ids    = { for r in local.monitoring_other_regions : r => replace(title(replace(r, "-", " ")), " ", "") }
  # The primary region's link keeps its name when regions are added.
  monitoring_sinks = local.monitoring == null ? {} : try(local.monitoring.sinks, local.monitoring.sink_arn == null ? {} : { (var.aws.primary_region) = local.monitoring.sink_arn })

  monitoring_template = local.monitoring == null ? null : {
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Jumpstart monitoring: read-only role, OAM link and alert forwarding"
    Conditions = merge(
      { IsPrimary = { "Fn::Equals" = [{ Ref = "AWS::Region" }, var.aws.primary_region] } },
      { for r, id in local.monitoring_region_ids : "In${id}" => { "Fn::Equals" = [{ Ref = "AWS::Region" }, r] } if contains(keys(local.monitoring_sinks), r) },
    )
    Resources = merge(
      {
        MonitorRole = {
          Type      = "AWS::IAM::Role"
          Condition = "IsPrimary"
          Properties = {
            RoleName                 = local.monitoring.role
            Description              = "Jumpstart reads metrics, alarms, logs and findings here. Managed by Jumpstart; turn off with monitoring.enabled."
            AssumeRolePolicyDocument = local.monitoring_trust
            MaxSessionDuration       = 3600
            Policies = [{
              PolicyName = "read"
              PolicyDocument = {
                Version = "2012-10-17"
                Statement = [{
                  Effect   = "Allow"
                  Action   = concat(local.monitoring_read_actions, local.monitoring.read_logs ? local.monitoring_log_actions : [])
                  Resource = "*"
                }]
              }
            }]
            # Lets the role be used from outside the organization, past the
            # data perimeter.
            Tags = [{ Key = "jumpstart:external-access", Value = "true" }]
          }
        }
      },
      # A filter, because a conditional's two branches would differ in type.
      { for k, v in {
        Link = {
          Type      = "AWS::Oam::Link"
          Condition = "IsPrimary"
          Properties = {
            LabelTemplate  = "$AccountName"
            ResourceTypes  = local.monitoring.share
            SinkIdentifier = try(local.monitoring_sinks[var.aws.primary_region], "")
          }
        }
      } : k => v if contains(keys(local.monitoring_sinks), var.aws.primary_region) },
      { for r, id in local.monitoring_region_ids : "Link${id}" => {
        Type      = "AWS::Oam::Link"
        Condition = "In${id}"
        Properties = {
          LabelTemplate  = "$AccountName"
          ResourceTypes  = local.monitoring.share
          SinkIdentifier = local.monitoring_sinks[r]
        }
      } if contains(keys(local.monitoring_sinks), r) },
      { for k, v in {
        EventsRole = {
          Type      = "AWS::IAM::Role"
          Condition = "IsPrimary"
          Properties = {
            RoleName    = local.monitoring.events_role
            Description = "EventBridge sends alerts to Jumpstart's bus. Managed by Jumpstart."
            AssumeRolePolicyDocument = {
              Version = "2012-10-17"
              Statement = [{
                Effect    = "Allow"
                Principal = { Service = "events.amazonaws.com" }
                Action    = "sts:AssumeRole"
                Condition = { StringEquals = { "aws:SourceAccount" = { Ref = "AWS::AccountId" } } }
              }]
            }
            Policies = [{
              PolicyName = "put-events"
              PolicyDocument = {
                Version   = "2012-10-17"
                Statement = [{ Effect = "Allow", Action = "events:PutEvents", Resource = local.monitoring.event_bus_arn }]
              }
            }]
          }
        }
        AlertsRule = {
          Type = "AWS::Events::Rule"
          Properties = {
            Name        = local.monitoring.rule
            Description = "Forwards alarms, findings and Health events to Jumpstart. Managed by Jumpstart."
            State       = "ENABLED"
            EventPattern = {
              source        = sort(distinct([for e in values(local.monitoring.forward) : e.source]))
              "detail-type" = sort(distinct([for e in values(local.monitoring.forward) : e.detail_type]))
            }
            Targets = [{
              Id  = "jumpstart"
              Arn = local.monitoring.event_bus_arn
              # The role made in the primary region.
              RoleArn = { "Fn::If" = ["IsPrimary", { "Fn::GetAtt" = ["EventsRole", "Arn"] }, { "Fn::Sub" = "arn:$${AWS::Partition}:iam::$${AWS::AccountId}:role/${local.monitoring.events_role}" }] }
            }]
          }
        }
      } : k => v if length(local.monitoring.forward) > 0 },
    )
    Outputs = {
      MonitorRoleArn = { Condition = "IsPrimary", Value = { "Fn::GetAtt" = ["MonitorRole", "Arn"] } }
    }
  }
}

resource "aws_cloudformation_stack_set" "monitoring" {
  count            = local.monitoring == null ? 0 : 1
  name             = local.monitoring.stackset
  description      = "Jumpstart monitoring: read role, OAM link and alert forwarding."
  permission_model = "SERVICE_MANAGED"
  capabilities     = ["CAPABILITY_NAMED_IAM"]
  template_body    = jsonencode(local.monitoring_template)
  tags             = var.tags

  auto_deployment {
    enabled                          = true
    retain_stacks_on_account_removal = false
  }

  lifecycle {
    ignore_changes = [administration_role_arn]
  }

  depends_on = [aws_organizations_organization.this]
}

resource "aws_cloudformation_stack_set_instance" "monitoring" {
  count                     = local.monitoring == null ? 0 : 1
  stack_set_name            = aws_cloudformation_stack_set.monitoring[0].name
  stack_set_instance_region = var.aws.primary_region

  deployment_targets {
    # Suspended and Sandbox accounts aren't monitored. Adopted has its own
    # StackSet (adopted.tf).
    organizational_unit_ids = [for k in var.aws.top_ous : local.ou_ids[k] if !contains(["Suspended", var.aws.sandbox.ou, local.adopted_ou], k)]
    # The hub account can't link to itself.
    account_filter_type = length(local.monitoring_skip) == 0 ? null : "DIFFERENCE"
    accounts            = length(local.monitoring_skip) == 0 ? null : local.monitoring_skip
  }
}

# The other regions: alerts, and a link where Jumpstart has a sink.
resource "aws_cloudformation_stack_instances" "monitoring_regions" {
  count          = length(local.monitoring_other_regions) == 0 ? 0 : 1
  stack_set_name = aws_cloudformation_stack_set.monitoring[0].name
  regions        = local.monitoring_other_regions

  deployment_targets {
    organizational_unit_ids = [for k in var.aws.top_ous : local.ou_ids[k] if !contains(["Suspended", var.aws.sandbox.ou, local.adopted_ou], k)]
    account_filter_type     = length(local.monitoring_skip) == 0 ? null : "DIFFERENCE"
    accounts                = length(local.monitoring_skip) == 0 ? null : local.monitoring_skip
  }

  operation_preferences {
    region_concurrency_type = "PARALLEL"
  }

  depends_on = [aws_cloudformation_stack_set_instance.monitoring]
}

# The management account's own role: the bill, budgets and Health.
resource "aws_iam_role" "monitoring_mgmt" {
  count                = local.monitoring == null ? 0 : 1
  name                 = local.monitoring.mgmt_role
  description          = "Jumpstart reads cost, budgets and org-wide Health. Managed by Jumpstart; turn off with monitoring.enabled."
  assume_role_policy   = jsonencode(local.monitoring_trust)
  max_session_duration = 3600
  tags                 = merge(var.tags, { "jumpstart:external-access" = "true" })
}

resource "aws_iam_role_policy" "monitoring_mgmt" {
  count = local.monitoring == null ? 0 : 1
  name  = "read"
  role  = aws_iam_role.monitoring_mgmt[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "budgets:ViewBudget",
        "ce:GetAnomalies", "ce:GetAnomalyMonitors", "ce:GetCostAndUsage", "ce:GetCostForecast",
        "health:DescribeAffectedAccountsForOrganization", "health:DescribeAffectedEntitiesForOrganization",
        "health:DescribeEventDetailsForOrganization", "health:DescribeEventsForOrganization",
        "organizations:DescribeAccount", "organizations:DescribeOrganization", "organizations:ListAccounts",
      ]
      Resource = "*"
    }]
  })
}

# StackSets skip the management account, so its alarms go to Jumpstart from here:
# the GitHub access app runs in it. Not its GuardDuty findings, which the security
# account forwards already.
locals {
  monitoring_mgmt_forward = try({ for k, e in local.monitoring.forward : k => e if contains(["alarms", "health"], k) && can(local.monitoring.mgmt_rule) }, {})
}

resource "aws_iam_role" "monitoring_mgmt_events" {
  count       = length(local.monitoring_mgmt_forward) > 0 ? 1 : 0
  name        = local.monitoring.mgmt_events_role
  description = "EventBridge sends alerts to Jumpstart's bus. Managed by Jumpstart."
  tags        = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = aws_organizations_organization.this.master_account_id } }
    }]
  })
}

resource "aws_iam_role_policy" "monitoring_mgmt_events" {
  count = length(aws_iam_role.monitoring_mgmt_events)
  name  = "put-events"
  role  = aws_iam_role.monitoring_mgmt_events[0].id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "events:PutEvents", Resource = local.monitoring.event_bus_arn }]
  })
}

resource "aws_cloudwatch_event_rule" "monitoring_mgmt" {
  count       = length(aws_iam_role.monitoring_mgmt_events)
  name        = local.monitoring.mgmt_rule
  description = "Forwards alarms and Health events to Jumpstart. Managed by Jumpstart."
  tags        = var.tags
  event_pattern = jsonencode({
    source        = sort([for e in values(local.monitoring_mgmt_forward) : e.source])
    "detail-type" = sort([for e in values(local.monitoring_mgmt_forward) : e.detail_type])
  })
}

resource "aws_cloudwatch_event_target" "monitoring_mgmt" {
  count     = length(aws_cloudwatch_event_rule.monitoring_mgmt)
  rule      = aws_cloudwatch_event_rule.monitoring_mgmt[0].name
  target_id = "jumpstart"
  arn       = local.monitoring.event_bus_arn
  role_arn  = aws_iam_role.monitoring_mgmt_events[0].arn
}
