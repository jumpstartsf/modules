# One Redis, run as Valkey (its open-source continuation, which ordinary Redis
# clients work with) on ElastiCache. The dev container runs the same engine,
# so a service reads REDIS_URL in both places and needs no other change.
#
# Nodes, not ElastiCache Serverless: that only runs in cluster mode, which the
# app's Redis library would have to support, unlike the copy on a laptop.
#
# TLS and a password, never public, reachable only from services that add a
# rule to its security group. The password is made here, kept in Secrets
# Manager and passed in write-only arguments, so it is never in state.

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

  # AWS's default can drop data to make room, which loses queued jobs.
  parameter {
    name  = "maxmemory-policy"
    value = local.c.eviction
  }
}

# ---- Password ------------------------------------------------------------------
# Stored first and read back, so an apply that stops halfway picks up the same
# password instead of making a second one.

ephemeral "aws_secretsmanager_random_password" "this" {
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
  secret_string_wo         = ephemeral.aws_secretsmanager_random_password.this.random_password
  secret_string_wo_version = var.password_version
}

ephemeral "aws_secretsmanager_secret_version" "password" {
  secret_id  = aws_secretsmanager_secret_version.password.secret_id
  version_id = aws_secretsmanager_secret_version.password.version_id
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

  # One shard: every key in one place, as on a laptop.
  num_cache_clusters         = local.c.copies
  automatic_failover_enabled = local.c.copies > 1
  multi_az_enabled           = local.c.copies > 1

  subnet_group_name  = aws_elasticache_subnet_group.this.name
  security_group_ids = [aws_security_group.this.id]

  at_rest_encryption_enabled = true
  transit_encryption_enabled = true
  auth_token_wo              = ephemeral.aws_secretsmanager_secret_version.password.secret_string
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
  secret_string_wo         = "rediss://:${ephemeral.aws_secretsmanager_secret_version.password.secret_string}@${aws_elasticache_replication_group.this.primary_endpoint_address}:6379"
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
