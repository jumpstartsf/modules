# The ECS platform for one environment: a cluster and one HTTPS load balancer
# that every service in the environment shares, plus GitHub's OIDC provider so
# service repos can deploy without keys. One load balancer per environment
# instead of per service saves about $16 a month for each extra service.
# The scale adds Container Insights, WAF, an alerts topic, access logs and
# the role blue-green deploys need.

resource "aws_ecs_cluster" "this" {
  name = var.platform.cluster
  tags = var.tags

  # disabled | enabled | enhanced, from features.service.container_insights.
  # Paid per metric; enhanced adds per-task and per-container metrics.
  setting {
    name  = "containerInsights"
    value = var.platform.container_insights
  }
}

# Protected environments run on regular Fargate. Others use Fargate Spot,
# which costs much less and may stop a task with two minutes' notice.
resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy {
    capacity_provider = var.platform.protected ? "FARGATE" : "FARGATE_SPOT"
    weight            = 1
  }
}

# ---- Load balancer ---------------------------------------------------------

resource "aws_security_group" "alb" {
  name        = var.platform.security_group
  description = "Load balancer for ${var.platform.env}: HTTPS in, to tasks in the VPC."
  vpc_id      = var.network.vpc_id
  tags        = merge(var.tags, { Name = var.platform.security_group })
}

# Public by design: the stacks pass Cloudflare's ranges as ingress_cidrs, so
# only Cloudflare reaches it; the default is for a stack that doesn't.
#trivy:ignore:aws-ec2-no-public-ingress-sgr
resource "aws_vpc_security_group_ingress_rule" "alb" {
  for_each          = { for pair in setproduct(var.ingress_cidrs, [80, 443]) : "${pair[0]}/${pair[1]}" => pair }
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = each.value[0]
  from_port         = each.value[1]
  to_port           = each.value[1]
  ip_protocol       = "tcp"
  description       = each.value[1] == 80 ? "HTTP, redirected to HTTPS" : "HTTPS"
}

resource "aws_vpc_security_group_egress_rule" "alb" {
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = var.network.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 1024
  to_port           = 65535
  description       = "To tasks in this VPC"
}

resource "aws_lb" "this" {
  name                       = var.platform.load_balancer
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = var.network.public_subnet_ids
  security_groups            = [aws_security_group.alb.id]
  drop_invalid_header_fields = true
  enable_deletion_protection = var.platform.protected
  tags                       = var.tags

  dynamic "access_logs" {
    for_each = var.platform.access_logs == null ? [] : [var.platform.access_logs]
    content {
      bucket  = var.access_logs_bucket
      prefix  = access_logs.value.prefix
      enabled = true
    }
  }

  lifecycle {
    precondition {
      condition     = var.platform.access_logs == null || var.access_logs_bucket != null
      error_message = "features.logs.alb_access_logs is on: pass access_logs_bucket (the network log bucket from aws-log-archive)."
    }
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

# Services add host-based rules to this listener; unknown hosts get a 404.
resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.certificate_arn

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not found"
      status_code  = "404"
    }
  }
}

# ---- GitHub OIDC -----------------------------------------------------------
# Jumpstart accounts get GitHub's provider from the CI StackSet; this is only
# for an account outside it.

data "aws_caller_identity" "current" {}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_github_oidc ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}

# ---- Alerts ------------------------------------------------------------------
# Service alarms notify this topic. Subscribe the on-call address or a chat
# webhook to it once; Terraform doesn't manage the subscriptions.

resource "aws_sns_topic" "alerts" {
  count             = var.platform.alerts_topic == null ? 0 : 1
  name              = var.platform.alerts_topic
  kms_master_key_id = "alias/aws/sns"
  tags              = var.tags
}

# ---- Blue-green and canary deploys -------------------------------------------
# ECS moves traffic between each service's two target groups itself, by
# editing the listener rule with this role.

resource "aws_iam_role" "deploy_infra" {
  count = var.platform.deploy_infra_role == null ? 0 : 1
  name  = var.platform.deploy_infra_role
  tags  = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ecs.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "deploy_infra" {
  count      = var.platform.deploy_infra_role == null ? 0 : 1
  role       = aws_iam_role.deploy_infra[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonECSInfrastructureRolePolicyForLoadBalancers"
}

# ---- WAF ---------------------------------------------------------------------
# Cloudflare sits in front, so the load balancer only ever sees Cloudflare's
# addresses. The rate limit therefore keys on CF-Connecting-IP, and the IP
# reputation list (which checks the source address) is left out.

resource "aws_wafv2_web_acl" "this" {
  count       = var.platform.waf_acl == null ? 0 : 1
  name        = var.platform.waf_acl
  description = "Load balancer for ${var.platform.env}"
  scope       = "REGIONAL"
  tags        = var.tags

  default_action {
    allow {}
  }

  dynamic "rule" {
    for_each = {
      AWSManagedRulesCommonRuleSet         = 10
      AWSManagedRulesKnownBadInputsRuleSet = 20
    }
    content {
      name     = rule.key
      priority = rule.value
      override_action {
        none {}
      }
      statement {
        managed_rule_group_statement {
          vendor_name = "AWS"
          name        = rule.key
        }
      }
      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = rule.key
        sampled_requests_enabled   = true
      }
    }
  }

  rule {
    name     = "rate-limit-per-client"
    priority = 30
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit
        aggregate_key_type = "FORWARDED_IP"
        forwarded_ip_config {
          header_name       = "CF-Connecting-IP"
          fallback_behavior = "MATCH"
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-limit-per-client"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = var.platform.waf_acl
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl_association" "this" {
  count        = var.platform.waf_acl == null ? 0 : 1
  resource_arn = aws_lb.this.arn
  web_acl_arn  = aws_wafv2_web_acl.this[0].arn
}
