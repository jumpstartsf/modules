# A Redis cache or job queue on ElastiCache, running Valkey, which ordinary
# Redis clients work with. Services read its address from REDIS_URL, the same
# as in the dev container.
#
# It uses TLS and a password, is never public, and is reachable only from the
# services that use it. The password is kept in Secrets Manager, never in
# Terraform's state.

locals {
  c     = var.cache
  major = split(".", local.c.version)[0]
}

resource "aws_elasticache_subnet_group" "this" {
  name       = local.c.subnet_group
  subnet_ids = var.network.subnet_ids
  tags       = var.tags
}

# No rules of its own: each service that uses the cache adds one.
resource "aws_security_group" "this" {
  name        = local.c.security_group
  description = "${local.c.name} cache in ${local.c.env}: in from its services only."
  vpc_id      = var.network.vpc_id
  tags        = merge(var.tags, { Name = local.c.security_group })
}

resource "aws_elasticache_parameter_group" "this" {
  name   = local.c.parameter_group
  family = "valkey${local.major}"
  tags   = var.tags

  # Refuse new data when full instead of dropping queued jobs.
  parameter {
    name  = "maxmemory-policy"
    value = local.c.eviction
  }
}

# ---- Password ------------------------------------------------------------------
# Stored first and read back, so an apply that stops halfway picks up the same
# password. With plan_only neither is asked for, and the text in its place only
# lets the plan finish: an apply fails on the regex.

ephemeral "aws_secretsmanager_random_password" "this" {
  count               = var.plan_only ? 0 : 1
  password_length     = 64
  exclude_punctuation = true # it goes in a URL
}

resource "aws_secretsmanager_secret" "password" {
  name        = "${local.c.secret_prefix}-password"
  description = "Password of the ${local.c.name} cache in ${local.c.env}. Services read the -url secret."
  tags        = var.tags
}

resource "aws_secretsmanager_secret_version" "password" {
  secret_id                = aws_secretsmanager_secret.password.id
  secret_string_wo         = local.new_password
  secret_string_wo_version = var.password_version
}

ephemeral "aws_secretsmanager_secret_version" "password" {
  count      = var.plan_only ? 0 : 1
  secret_id  = aws_secretsmanager_secret_version.password.secret_id
  version_id = aws_secretsmanager_secret_version.password.version_id
}

locals {
  not_read     = "not-read-while-planning"
  new_password = var.plan_only ? (terraform.applying ? regex("^$", local.not_read) : local.not_read) : ephemeral.aws_secretsmanager_random_password.this[0].random_password
  password     = var.plan_only ? (terraform.applying ? regex("^$", local.not_read) : local.not_read) : ephemeral.aws_secretsmanager_secret_version.password[0].secret_string
}

# ---- Cache ---------------------------------------------------------------------

resource "aws_elasticache_replication_group" "this" {
  replication_group_id = local.c.identifier
  description          = "${local.c.name} cache in ${local.c.env}"

  engine               = "valkey"
  engine_version       = local.c.version
  node_type            = local.c.size
  parameter_group_name = aws_elasticache_parameter_group.this.name
  port                 = 6379

  # One shard, so any Redis client works.
  num_cache_clusters         = local.c.copies
  automatic_failover_enabled = local.c.copies > 1
  multi_az_enabled           = local.c.copies > 1

  subnet_group_name  = aws_elasticache_subnet_group.this.name
  security_group_ids = [aws_security_group.this.id]

  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  auth_token_wo              = local.password
  auth_token_wo_version      = var.password_version
  auth_token_update_strategy = "ROTATE"

  snapshot_retention_limit   = local.c.snapshot_days
  final_snapshot_identifier  = local.c.final_snapshot ? "${local.c.identifier}-final" : null
  auto_minor_version_upgrade = true
  apply_immediately          = !local.c.protected
  tags                       = var.tags
}

# What services read as REDIS_URL. rediss is Redis over TLS.
resource "aws_secretsmanager_secret" "url" {
  name        = "${local.c.secret_prefix}-url"
  description = "REDIS_URL of the ${local.c.name} cache in ${local.c.env}."
  tags        = var.tags
}

resource "aws_secretsmanager_secret_version" "url" {
  secret_id                = aws_secretsmanager_secret.url.id
  secret_string_wo         = "rediss://:${local.password}@${aws_elasticache_replication_group.this.primary_endpoint_address}:6379"
  secret_string_wo_version = var.password_version
}

# ---- Alarm ---------------------------------------------------------------------

resource "aws_cloudwatch_metric_alarm" "memory" {
  count               = local.c.alarms ? 1 : 0
  alarm_name          = local.c.alarm_name
  alarm_description   = "The ${local.c.name} cache in ${local.c.env} has been over 80% full for 15 minutes. ${local.c.eviction == "noeviction" ? "Full, it refuses new data" : "Full, it drops data"}: remove keys or set a larger size."
  namespace           = "AWS/ElastiCache"
  metric_name         = "DatabaseMemoryUsagePercentage"
  dimensions          = { CacheClusterId = "${local.c.identifier}-001" }
  statistic           = "Maximum"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 80
  period              = 300
  evaluation_periods  = 3
  alarm_actions       = [var.alerts_topic_arn]
  ok_actions          = [var.alerts_topic_arn]
  tags                = var.tags

  lifecycle {
    precondition {
      condition     = var.alerts_topic_arn != null
      error_message = "The memory alarm needs alerts_topic_arn."
    }
  }
}
