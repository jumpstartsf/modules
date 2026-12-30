# One service on ECS Fargate: its image registry, logs, roles, load balancer
# rule, autoscaling, and the role its repo deploys with. The scale can add a
# minimum number of tasks, request scaling, alarms that roll back a bad deploy,
# and blue-green or canary deploys.
#
# Terraform manages the service, and the service's repo deploys its image.
# Tasks start once the first deploy has pushed one.

locals {
  s      = var.service
  has_db = var.database != null
  secrets = concat(
    local.has_db ? [var.database.secret_arn] : [],
    var.cache == null ? [] : [var.cache.secret_arn],
  )
  # Terraform's apply role, the account's break-glass admins, the role the
  # organization reaches a new account with, and root, so nobody can lock
  # themselves out.
  registry_admins = [for who in distinct([
    "role/aws-*-terraform-apply-role",
    "role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_aws-${local.s.env}-admin-ps_*",
    "role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_${coalesce(try(local.s.admin_permission_set, null), "aws-${local.s.env}-admin-ps")}_*",
    "role/OrganizationAccountAccessRole",
    "root",
  ]) : "arn:aws:iam::${data.aws_caller_identity.current.account_id}:${who}"]
  shifted = local.s.deployment != "rolling" # blue-green or canary
  # Target groups that can carry live traffic.
  live_tg_suffixes = concat([aws_lb_target_group.this.arn_suffix], local.shifted ? [aws_lb_target_group.alt[0].arn_suffix] : [])
  ecs_trust = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
    }]
  })
}

# ---- Image registry and logs -----------------------------------------------

resource "aws_ecr_repository" "this" {
  name                 = local.s.ecr_repository
  image_tag_mutability = "IMMUTABLE"
  tags                 = var.tags

  image_scanning_configuration {
    scan_on_push = true
  }
  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  repository = aws_ecr_repository.this.name
  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Drop untagged images after 7 days"
        selection    = { tagStatus = "untagged", countType = "sinceImagePushed", countUnit = "days", countNumber = 7 }
        action       = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the last ${local.s.ecr_keep_images} images"
        selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = local.s.ecr_keep_images }
        action       = { type = "expire" }
      },
    ]
  })
}

data "aws_caller_identity" "current" {}

# Only the deploy role adds images, so what a release copies from here is what
# the pipeline built. Nobody deletes images or changes the registry's settings
# but CI and an account's admins. Release environments may copy the images this
# one ran.
resource "aws_ecr_repository_policy" "this" {
  repository = aws_ecr_repository.this.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid       = "OnlyDeploysPush"
        Effect    = "Deny"
        Principal = "*"
        Action    = "ecr:PutImage"
        Condition = { ArnNotEquals = { "aws:PrincipalArn" = aws_iam_role.deploy.arn } }
      },
      {
        Sid       = "OnlyAdminsChangeTheRegistry"
        Effect    = "Deny"
        Principal = "*"
        Action = [
          "ecr:BatchDeleteImage", "ecr:DeleteLifecyclePolicy", "ecr:DeleteRepository", "ecr:DeleteRepositoryPolicy",
          "ecr:PutImageTagMutability", "ecr:PutLifecyclePolicy", "ecr:SetRepositoryPolicy",
        ]
        Condition = { ArnNotLike = { "aws:PrincipalArn" = local.registry_admins } }
      },
      ], length(var.release_pullers) == 0 ? [] : [{
        Sid       = "ReleaseEnvironmentsPull"
        Effect    = "Allow"
        Principal = { AWS = distinct([for p in var.release_pullers : "arn:aws:iam::${p.account_id}:root"]) }
        Action    = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:DescribeImages", "ecr:GetDownloadUrlForLayer"]
        Condition = {
          ArnEquals = { "aws:PrincipalArn" = [for p in var.release_pullers : "arn:aws:iam::${p.account_id}:role/${p.deploy_role}"] }
        }
    }])
  })
}

moved {
  from = aws_ecr_repository_policy.release_pull[0]
  to   = aws_ecr_repository_policy.this
}

resource "aws_cloudwatch_log_group" "this" {
  name              = local.s.log_group
  retention_in_days = local.s.log_retention
  tags              = var.tags
}

# ---- Roles -----------------------------------------------------------------

# Used by ECS itself: pull the image, write logs, read the service's secrets.
resource "aws_iam_role" "exec" {
  name               = local.s.exec_role
  assume_role_policy = local.ecs_trust
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "exec" {
  role       = aws_iam_role.exec.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "exec_secret" {
  count = length(local.secrets) > 0 ? 1 : 0
  name  = "read-database-secret" # and the cache's; renaming it would drop access while it is replaced
  role  = aws_iam_role.exec.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "secretsmanager:GetSecretValue"
      Resource = local.secrets
    }]
  })
}

# Used by the app. Starts with no permissions; developers can add what the app
# needs, within the workload boundary.
resource "aws_iam_role" "task" {
  name                 = local.s.task_role
  path                 = "/app/"
  assume_role_policy   = local.ecs_trust
  permissions_boundary = var.boundary_policy_arn
  tags                 = var.tags
}

# ---- Task definition and service -------------------------------------------

resource "aws_ecs_task_definition" "this" {
  family                   = local.s.task_family
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = tostring(local.s.cpu)
  memory                   = tostring(local.s.memory)
  execution_role_arn       = aws_iam_role.exec.arn
  task_role_arn            = aws_iam_role.task.arn
  tags                     = var.tags

  runtime_platform {
    cpu_architecture        = local.s.architecture
    operating_system_family = "LINUX"
  }

  container_definitions = jsonencode([{
    name      = local.s.name
    image     = "${aws_ecr_repository.this.repository_url}:initial"
    essential = true
    portMappings = [{
      containerPort = local.s.port
      protocol      = "tcp"
    }]
    environment = local.has_db ? [
      { name = "DB_HOST", value = var.database.host },
      { name = "DB_PORT", value = tostring(var.database.port) },
      { name = "DB_NAME", value = var.database.name },
    ] : []
    secrets = concat(local.has_db ? [
      { name = "DB_USER", valueFrom = "${var.database.secret_arn}:username::" },
      { name = "DB_PASSWORD", valueFrom = "${var.database.secret_arn}:password::" },
      ] : [], var.cache == null ? [] : [
      { name = "REDIS_URL", valueFrom = var.cache.secret_arn },
    ])
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.this.name
        awslogs-region        = data.aws_region.current.region
        awslogs-stream-prefix = local.s.name
      }
    }
  }])
}

data "aws_region" "current" {}

resource "aws_security_group" "this" {
  name        = local.s.security_group
  description = "${local.s.name} tasks in ${local.s.env}: in from the load balancer only."
  vpc_id      = var.network.vpc_id
  tags        = merge(var.tags, { Name = local.s.security_group })
}

resource "aws_vpc_security_group_ingress_rule" "from_alb" {
  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = var.platform.alb_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = local.s.port
  to_port                      = local.s.port
  description                  = "From the load balancer"
}

# Outbound HTTPS only, and the database.
#trivy:ignore:aws-ec2-no-public-egress-sgr
resource "aws_vpc_security_group_egress_rule" "https" {
  security_group_id = aws_security_group.this.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  description       = "HTTPS out"
}

resource "aws_vpc_security_group_egress_rule" "database" {
  count                        = local.has_db ? 1 : 0
  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = var.database.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = var.database.port
  to_port                      = var.database.port
  description                  = "To its database"
}

resource "aws_vpc_security_group_ingress_rule" "database" {
  count                        = local.has_db ? 1 : 0
  security_group_id            = var.database.security_group_id
  referenced_security_group_id = aws_security_group.this.id
  ip_protocol                  = "tcp"
  from_port                    = var.database.port
  to_port                      = var.database.port
  description                  = "From ${local.s.name}"
}

resource "aws_vpc_security_group_egress_rule" "cache" {
  count                        = var.cache == null ? 0 : 1
  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = var.cache.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = var.cache.port
  to_port                      = var.cache.port
  description                  = "To its cache"
}

resource "aws_vpc_security_group_ingress_rule" "cache" {
  count                        = var.cache == null ? 0 : 1
  security_group_id            = var.cache.security_group_id
  referenced_security_group_id = aws_security_group.this.id
  ip_protocol                  = "tcp"
  from_port                    = var.cache.port
  to_port                      = var.cache.port
  description                  = "From ${local.s.name}"
}

resource "aws_lb_target_group" "this" {
  name                 = local.s.target_group
  port                 = local.s.port
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = var.network.vpc_id
  deregistration_delay = 30
  tags                 = var.tags

  health_check {
    path                = local.s.health_check
    matcher             = "200-399"
    interval            = 15
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

# Blue-green and canary: the second target group the new revision starts in.
resource "aws_lb_target_group" "alt" {
  count                = local.shifted ? 1 : 0
  name                 = local.s.alt_target_group
  port                 = local.s.port
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = var.network.vpc_id
  deregistration_delay = 30
  tags                 = var.tags

  health_check {
    path                = local.s.health_check
    matcher             = "200-399"
    interval            = 15
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

# Rolling deploys: forward to the one target group.
resource "aws_lb_listener_rule" "this" {
  count        = local.shifted ? 0 : 1
  listener_arn = var.platform.https_listener_arn
  priority     = var.listener_priority
  tags         = var.tags

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }

  condition {
    host_header {
      values = [local.s.host]
    }
  }
}

# Blue-green and canary: ECS shifts the traffic, so Terraform leaves the
# weights alone. The different priority lets a service change strategy without
# a gap.
resource "aws_lb_listener_rule" "shifted" {
  count        = local.shifted ? 1 : 0
  listener_arn = var.platform.https_listener_arn
  priority     = var.listener_priority + 1000
  tags         = var.tags

  action {
    type = "forward"
    forward {
      target_group {
        arn    = aws_lb_target_group.this.arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.alt[0].arn
        weight = 0
      }
    }
  }

  condition {
    host_header {
      values = [local.s.host]
    }
  }

  lifecycle {
    ignore_changes = [action]
  }
}

resource "aws_ecs_service" "this" {
  name                              = local.s.service_name
  cluster                           = var.platform.cluster_arn
  task_definition                   = aws_ecs_task_definition.this.arn
  desired_count                     = local.s.scale.min
  health_check_grace_period_seconds = 30
  propagate_tags                    = "SERVICE"
  tags                              = var.tags

  capacity_provider_strategy {
    capacity_provider = local.s.protected ? "FARGATE" : "FARGATE_SPOT"
    weight            = 1
  }

  network_configuration {
    subnets          = var.network.subnet_ids
    security_groups  = [aws_security_group.this.id]
    assign_public_ip = var.platform.public_tasks
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.this.arn
    container_name   = local.s.name
    container_port   = local.s.port

    dynamic "advanced_configuration" {
      for_each = local.shifted ? [1] : []
      content {
        alternate_target_group_arn = aws_lb_target_group.alt[0].arn
        production_listener_rule   = aws_lb_listener_rule.shifted[0].arn
        role_arn                   = var.platform.deploy_infra_role_arn
      }
    }
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  # Blue-green: start the new version beside the old, move all traffic, and
  # keep the old for 10 minutes. Canary: 10% first.
  dynamic "deployment_configuration" {
    for_each = local.shifted ? [1] : []
    content {
      strategy             = local.s.deployment == "canary" ? "CANARY" : "BLUE_GREEN"
      bake_time_in_minutes = 10

      dynamic "canary_configuration" {
        for_each = local.s.deployment == "canary" ? [1] : []
        content {
          canary_percent              = 10
          canary_bake_time_in_minutes = 10
        }
      }
    }
  }

  # A deploy that sets off an alarm rolls back.
  dynamic "alarms" {
    for_each = local.s.alarms ? [1] : []
    content {
      alarm_names = [aws_cloudwatch_metric_alarm.errors[0].alarm_name]
      enable      = true
      rollback    = true
    }
  }

  lifecycle {
    # CI deploys new revisions; autoscaling owns the task count.
    ignore_changes = [task_definition, desired_count]

    precondition {
      condition     = !local.shifted || var.platform.deploy_infra_role_arn != null
      error_message = "${local.s.deployment} deploys need the platform's deploy_infra_role_arn."
    }
    precondition {
      condition     = !local.s.alarms || var.platform.alerts_topic_arn != null
      error_message = "Alarms need the platform's alerts_topic_arn."
    }
  }

  depends_on = [aws_lb_listener_rule.this, aws_lb_listener_rule.shifted]
}

resource "aws_appautoscaling_target" "this" {
  service_namespace  = "ecs"
  resource_id        = "service/${var.platform.cluster_name}/${aws_ecs_service.this.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = local.s.scale.min
  max_capacity       = local.s.scale.max
}

# Scales on requests per task. Rolling deploys only.
resource "aws_appautoscaling_policy" "requests" {
  count              = local.s.scale_on_requests && !local.shifted ? 1 : 0
  name               = "${local.s.service_name}-requests"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.this.service_namespace
  resource_id        = aws_appautoscaling_target.this.resource_id
  scalable_dimension = aws_appautoscaling_target.this.scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value = local.s.requests_per_task
    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"
      resource_label         = "${var.platform.alb_arn_suffix}/${aws_lb_target_group.this.arn_suffix}"
    }
  }
}

# ---- Alarms ----------------------------------------------------------------
# Server errors and failed health checks, sent to the environment's alerts
# topic.

resource "aws_cloudwatch_metric_alarm" "errors" {
  count               = local.s.alarms ? 1 : 0
  alarm_name          = "${local.s.alarm_prefix}-5xx-alarm"
  alarm_description   = "${local.s.name} in ${local.s.env} returned more than 10 server errors a minute for 3 minutes."
  comparison_operator = "GreaterThanThreshold"
  threshold           = 10
  evaluation_periods  = 3
  datapoints_to_alarm = 3
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.platform.alerts_topic_arn]
  ok_actions          = [var.platform.alerts_topic_arn]
  tags                = var.tags

  metric_query {
    id          = "errors"
    expression  = join(" + ", [for i, _ in local.live_tg_suffixes : "FILL(m${i}, 0)"])
    label       = "5xx from ${local.s.name}"
    return_data = true
  }

  dynamic "metric_query" {
    for_each = local.live_tg_suffixes
    content {
      id = "m${metric_query.key}"
      metric {
        namespace   = "AWS/ApplicationELB"
        metric_name = "HTTPCode_Target_5XX_Count"
        period      = 60
        stat        = "Sum"
        dimensions = {
          LoadBalancer = var.platform.alb_arn_suffix
          TargetGroup  = metric_query.value
        }
      }
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "unhealthy" {
  count               = local.s.alarms ? 1 : 0
  alarm_name          = "${local.s.alarm_prefix}-unhealthy-alarm"
  alarm_description   = "${local.s.name} in ${local.s.env} had tasks failing health checks for 5 minutes."
  namespace           = "AWS/ApplicationELB"
  metric_name         = "UnHealthyHostCount"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 5
  comparison_operator = "GreaterThanThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  alarm_actions       = [var.platform.alerts_topic_arn]
  ok_actions          = [var.platform.alerts_topic_arn]
  tags                = var.tags
  dimensions = {
    LoadBalancer = var.platform.alb_arn_suffix
    TargetGroup  = aws_lb_target_group.this.arn_suffix
  }
}

resource "aws_appautoscaling_policy" "cpu" {
  name               = "${local.s.service_name}-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.this.service_namespace
  resource_id        = aws_appautoscaling_target.this.resource_id
  scalable_dimension = aws_appautoscaling_target.this.scalable_dimension

  target_tracking_scaling_policy_configuration {
    target_value = local.s.scale.cpu_target
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}

# ---- Deploy role -----------------------------------------------------------
# Lets the service's repo push images and deploy them, and nothing else. For a
# release, it can also copy images from the source environment.

resource "aws_iam_role" "deploy" {
  name = local.s.deploy_role
  tags = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = var.github_oidc_provider_arn }
      # Like, not Equals: a release environment on GitHub Free trusts a tag
      # pattern.
      Condition = {
        StringEquals = { "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com" }
        StringLike   = { "token.actions.githubusercontent.com:sub" = local.s.deploy_subjects }
      }
    }]
  })
}

resource "aws_iam_role_policy" "deploy" {
  name = "deploy"
  role = aws_iam_role.deploy.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      {
        Sid      = "EcrLogin"
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Sid    = "PushImages"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload", "ecr:DescribeImages",
          "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart",
        ]
        Resource = aws_ecr_repository.this.arn
      },
      {
        Sid      = "RegisterRevisions"
        Effect   = "Allow"
        Action   = ["ecs:RegisterTaskDefinition", "ecs:DescribeTaskDefinition"]
        Resource = "*"
      },
      {
        Sid      = "RollOut"
        Effect   = "Allow"
        Action   = ["ecs:UpdateService", "ecs:DescribeServices"]
        Resource = aws_ecs_service.this.id
      },
      {
        Sid       = "PassTaskRoles"
        Effect    = "Allow"
        Action    = "iam:PassRole"
        Resource  = [aws_iam_role.exec.arn, aws_iam_role.task.arn]
        Condition = { StringEquals = { "iam:PassedToService" = "ecs-tasks.amazonaws.com" } }
      },
      ], var.release_source_repository_arn == null ? [] : [
      {
        # Copies released images from the source environment.
        Sid      = "PullReleaseImages"
        Effect   = "Allow"
        Action   = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:DescribeImages", "ecr:GetDownloadUrlForLayer"]
        Resource = var.release_source_repository_arn
      },
    ])
  })
}
