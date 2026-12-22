# ---- Jumpstart monitoring (docs/monitoring.md) ---------------------------------
# With monitoring on, Jumpstart can watch this org without holding a key:
#   aws-org-jumpstart-monitor-role   every member account: read-only on
#                                     metrics, alarms, logs, traces, findings
#                                     and resource state; trusts only
#                                     Jumpstart's reader role, with this
#                                     client's external ID
#   OAM link                          every member account, in each region
#                                     with a Jumpstart sink: shares metrics,
#                                     logs and traces into that sink
#   aws-org-jumpstart-alerts-rule     every member account, in every allowed
#                                     region: forwards alarm state changes,
#                                     GuardDuty findings and Health events to
#                                     Jumpstart's bus, as
#                                     aws-org-jumpstart-events-role
#   aws-mgmt-jumpstart-monitor-role   the management account: cost, budgets,
#                                     org-wide Health and the account list
# One service-managed StackSet, so accounts added later get it too. It is
# deployed to the primary region first, where the IAM roles are made (IAM is
# global), then to every other allowed region, which gets the rule and, where
# Jumpstart has a sink there, the link. Turning
# monitoring off removes all of it on the next apply. The baseline SCP stops
# anyone but CI and StackSets from changing these roles.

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

  # Named actions, not Get*: a wildcard would also read task definitions,
  # function settings and resource snapshots, where secrets sometimes sit.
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
  # Log lines can hold customer data, so reading them is its own switch.
  monitoring_log_actions = [
    "logs:FilterLogEvents", "logs:GetLogEvents", "logs:GetLogRecord", "logs:GetQueryResults",
    "logs:StartQuery", "logs:StopQuery",
  ]

  # Regions besides the primary, and a CloudFormation-safe name for each.
  monitoring_other_regions = local.monitoring == null ? [] : [for r in try(local.monitoring.regions, [var.aws.primary_region]) : r if r != var.aws.primary_region]
  monitoring_region_ids    = { for r in local.monitoring_other_regions : r => replace(title(replace(r, "-", " ")), " ", "") }
  # The primary's link keeps its logical ID, so adding regions doesn't
  # replace it (OAM allows one link per sink).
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
            # The data perimeter RCP lets roles with this tag be assumed from
            # outside the org.
            Tags = [{ Key = "jumpstart:external-access", Value = "true" }]
          }
        }
      },
      # A for filter, not a conditional: the two branches' types differ.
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
              # Other regions use the primary's role, made first.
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
    # Suspended denies everything, the StackSet too; nothing there to watch.
    # Sandbox holds people's experiments, whose alarms should page nobody.
    organizational_unit_ids = [for k in var.aws.top_ous : local.ou_ids[k] if !contains(["Suspended", var.aws.sandbox.ou], k)]
    # When Jumpstart watches itself, the hub account is in this org: OAM
    # can't link an account to its own sink, and the hub reads itself anyway.
    account_filter_type = length(local.monitoring_skip) == 0 ? null : "DIFFERENCE"
    accounts            = length(local.monitoring_skip) == 0 ? null : local.monitoring_skip
  }
}

# The other allowed regions: the alert rule, and a link where Jumpstart has a
# sink. After the primary, whose instance makes the roles they use.
resource "aws_cloudformation_stack_instances" "monitoring_regions" {
  count          = length(local.monitoring_other_regions) == 0 ? 0 : 1
  stack_set_name = aws_cloudformation_stack_set.monitoring[0].name
  regions        = local.monitoring_other_regions

  deployment_targets {
    organizational_unit_ids = [for k in var.aws.top_ous : local.ou_ids[k] if !contains(["Suspended", var.aws.sandbox.ou], k)]
    account_filter_type     = length(local.monitoring_skip) == 0 ? null : "DIFFERENCE"
    accounts                = length(local.monitoring_skip) == 0 ? null : local.monitoring_skip
  }

  operation_preferences {
    region_concurrency_type = "PARALLEL"
  }

  depends_on = [aws_cloudformation_stack_set_instance.monitoring]
}

# StackSets don't reach the management account, and it holds what the member
# accounts can't show: the bill, budgets and Health across the org.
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
