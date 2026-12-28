# The module against a mocked AWS: no account needed.

mock_provider "aws" {
  mock_ephemeral "aws_secretsmanager_random_password" {
    defaults = { random_password = "xxxxxxxxxxxxxxxx" }
  }
  mock_ephemeral "aws_secretsmanager_secret_version" {
    defaults = { secret_string = "xxxxxxxxxxxxxxxx" }
  }
}

variables {
  cache = {
    name            = "main"
    env             = "prod"
    protected       = true
    version         = "9.0"
    size            = "cache.t4g.micro"
    eviction        = "noeviction"
    copies          = 2
    snapshot_days   = 7
    final_snapshot  = true
    alarms          = true
    identifier      = "aws-prod-main-redis"
    subnet_group    = "aws-prod-main-cachesubnet"
    parameter_group = "aws-prod-main-cacheparams"
    security_group  = "aws-prod-main-cache-sg"
    secret_prefix   = "aws-prod-main-redis"
    alarm_name      = "aws-prod-main-redis-memory-alarm"
  }
  network          = { vpc_id = "vpc-0123", subnet_ids = ["subnet-1", "subnet-2"] }
  alerts_topic_arn = "arn:aws:sns:us-west-2:111111111111:mock-alerts-sns"
}

run "protected" {
  assert {
    condition     = aws_elasticache_replication_group.this.num_cache_clusters == 2 && aws_elasticache_replication_group.this.automatic_failover_enabled && aws_elasticache_replication_group.this.multi_az_enabled
    error_message = "A protected cache has a second copy in another zone, and fails over to it."
  }
  assert {
    condition     = aws_elasticache_replication_group.this.transit_encryption_enabled && aws_elasticache_replication_group.this.at_rest_encryption_enabled
    error_message = "A cache is encrypted in transit and at rest."
  }
  assert {
    condition     = aws_elasticache_parameter_group.this.family == "valkey9" && one(aws_elasticache_parameter_group.this.parameter).value == "noeviction"
    error_message = "A full cache refuses new data by default."
  }
  assert {
    condition     = aws_elasticache_replication_group.this.auth_token == null && aws_secretsmanager_secret_version.url.secret_string == null && aws_secretsmanager_secret_version.password.secret_string == null
    error_message = "The password must never reach the state."
  }
  assert {
    condition     = length(aws_cloudwatch_metric_alarm.memory) == 1
    error_message = "A protected cache warns before it is full."
  }
}

run "dev_is_one_node" {
  variables {
    cache = {
      name            = "main"
      env             = "dev"
      protected       = false
      version         = "8.2"
      size            = "cache.t4g.micro"
      eviction        = "allkeys-lru"
      copies          = 1
      snapshot_days   = 0
      final_snapshot  = false
      alarms          = false
      identifier      = "aws-dev-main-redis"
      subnet_group    = "aws-dev-main-cachesubnet"
      parameter_group = "aws-dev-main-cacheparams"
      security_group  = "aws-dev-main-cache-sg"
      secret_prefix   = "aws-dev-main-redis"
      alarm_name      = "aws-dev-main-redis-memory-alarm"
    }
    alerts_topic_arn = null
  }
  assert {
    condition     = !aws_elasticache_replication_group.this.automatic_failover_enabled && !aws_elasticache_replication_group.this.multi_az_enabled && length(aws_cloudwatch_metric_alarm.memory) == 0
    error_message = "Dev is one node: failover needs a second."
  }
  assert {
    condition     = aws_elasticache_parameter_group.this.family == "valkey8"
    error_message = "The parameter group follows the version."
  }
}

# CI's plan role can't read secrets, so it doesn't ask for them.
run "plan_role_reads_no_password" {
  command = plan
  variables { plan_only = true }

  assert {
    condition     = aws_elasticache_replication_group.this.auth_token_wo_version == 1
    error_message = "The plan still shows the cache with a password."
  }
}
