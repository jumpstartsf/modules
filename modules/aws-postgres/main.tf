# One Postgres database, as RDS (lowest fixed cost) or Aurora Serverless v2
# (scales with load, and can pause to zero when idle outside protected envs).
#
# Same contract either way: TLS required, encrypted, never public, the master
# password generated and rotated by RDS in Secrets Manager (never in state),
# reachable only from services that add a rule to its security group.
# Protected envs always get deletion protection, a final snapshot and their
# own KMS key. The client's scale decides the rest: a standby in a second AZ,
# readers, the recovery window, Enhanced Monitoring and Database Insights.

locals {
  d        = var.database
  major    = split(".", local.d.version)[0]
  rds      = local.d.mode == "rds"
  aurora   = local.d.mode == "aurora-serverless"
  advanced = local.d.insights == "advanced"
  tags     = merge(var.tags, local.d.backup_tag)
  key_arn  = local.d.customer_key ? aws_kms_key.this[0].arn : null
  # Aurora: the writer, then readers. A standby (multi_az) is one reader.
  aurora_readers = max(local.d.readers, local.d.multi_az ? 1 : 0)
  aurora_instances = concat(["writer"],
    local.aurora_readers >= 1 ? ["reader"] : [],
    [for i in range(2, local.aurora_readers + 1) : "reader${i}"],
  )
}

# ---- Encryption key ----------------------------------------------------------
# Protected databases only. A key can't be added to a database later without
# replacing it, and RDS snapshots can't be copied to another account without one.

data "aws_caller_identity" "current" {}

resource "aws_kms_key" "this" {
  count                   = local.d.customer_key ? 1 : 0
  description             = "${local.d.name} database in ${local.d.env}"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  tags                    = var.tags

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([{
      Sid       = "AccountAdmin"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
      Action    = "kms:*"
      Resource  = "*"
      }], length(var.key_user_account_ids) == 0 ? [] : [{
      Sid       = "CopySnapshots"
      Effect    = "Allow"
      Principal = { AWS = [for a in var.key_user_account_ids : "arn:aws:iam::${a}:root"] }
      Action    = ["kms:CreateGrant", "kms:Decrypt", "kms:DescribeKey", "kms:GenerateDataKey*", "kms:ReEncrypt*"]
      Resource  = "*"
    }])
  })
}

resource "aws_kms_alias" "this" {
  count         = local.d.customer_key ? 1 : 0
  name          = local.d.kms_alias
  target_key_id = aws_kms_key.this[0].key_id
}

# ---- Enhanced Monitoring -----------------------------------------------------

resource "aws_iam_role" "monitoring" {
  count = local.d.monitoring_seconds > 0 ? 1 : 0
  name  = local.d.monitoring_role
  tags  = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "monitoring.rds.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "monitoring" {
  count      = local.d.monitoring_seconds > 0 ? 1 : 0
  role       = aws_iam_role.monitoring[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

locals {
  monitoring_role_arn = local.d.monitoring_seconds > 0 ? aws_iam_role.monitoring[0].arn : null
}

resource "aws_db_subnet_group" "this" {
  name       = local.d.subnet_group
  subnet_ids = var.network.subnet_ids
  tags       = var.tags
}

# No rules of its own: each service that uses the database adds one.
resource "aws_security_group" "this" {
  name        = local.d.security_group
  description = "${local.d.name} database in ${local.d.env}: in from its services only."
  vpc_id      = var.network.vpc_id
  tags        = merge(var.tags, { Name = local.d.security_group })
}

# ---- RDS -------------------------------------------------------------------

resource "aws_db_parameter_group" "this" {
  count  = local.rds ? 1 : 0
  name   = local.d.parameter_group
  family = "postgres${local.major}"
  tags   = var.tags

  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }
}

resource "aws_db_instance" "this" {
  count = local.rds ? 1 : 0

  identifier            = local.d.identifier
  engine                = "postgres"
  engine_version        = local.d.version
  instance_class        = local.d.size
  allocated_storage     = local.d.storage_gb
  max_allocated_storage = local.d.max_storage_gb
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = local.key_arn

  db_name                             = local.d.db_name
  username                            = "app_admin"
  manage_master_user_password         = true
  iam_database_authentication_enabled = true

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.this.id]
  parameter_group_name   = aws_db_parameter_group.this[0].name
  publicly_accessible    = false

  multi_az                   = local.d.multi_az
  deletion_protection        = local.d.deletion_protection
  backup_retention_period    = local.d.backup_retention_days
  skip_final_snapshot        = !local.d.final_snapshot
  final_snapshot_identifier  = local.d.final_snapshot ? "${local.d.identifier}-final" : null
  copy_tags_to_snapshot      = true
  auto_minor_version_upgrade = true
  apply_immediately          = !local.d.protected
  tags                       = local.tags

  monitoring_interval = local.d.monitoring_seconds
  monitoring_role_arn = local.monitoring_role_arn
  # Standard Database Insights is the default and free for 7 days. Advanced
  # needs Performance Insights kept 15 months.
  database_insights_mode                = local.advanced ? "advanced" : null
  performance_insights_enabled          = local.advanced
  performance_insights_retention_period = local.advanced ? 465 : null
  performance_insights_kms_key_id       = local.advanced ? local.key_arn : null

  lifecycle {
    prevent_destroy = true
  }
}

# Read replicas: same size, same key, in any AZ. Not backed up themselves.
resource "aws_db_instance" "replica" {
  count = local.rds ? local.d.readers : 0

  identifier              = replace(local.d.identifier, "/-rds$/", "-r${count.index + 1}-rds")
  replicate_source_db     = aws_db_instance.this[0].identifier
  instance_class          = local.d.size
  storage_type            = "gp3"
  storage_encrypted       = true
  kms_key_id              = local.key_arn
  vpc_security_group_ids  = [aws_security_group.this.id]
  parameter_group_name    = aws_db_parameter_group.this[0].name
  publicly_accessible     = false
  skip_final_snapshot     = true
  backup_retention_period = 0
  monitoring_interval     = local.d.monitoring_seconds
  monitoring_role_arn     = local.monitoring_role_arn
  apply_immediately       = !local.d.protected
  tags                    = var.tags

  database_insights_mode                = local.advanced ? "advanced" : null
  performance_insights_enabled          = local.advanced
  performance_insights_retention_period = local.advanced ? 465 : null
  performance_insights_kms_key_id       = local.advanced ? local.key_arn : null
}

# ---- Aurora Serverless v2 --------------------------------------------------

resource "aws_rds_cluster_parameter_group" "this" {
  count  = local.aurora ? 1 : 0
  name   = local.d.parameter_group
  family = "aurora-postgresql${local.major}"
  tags   = var.tags

  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }
}

resource "aws_rds_cluster" "this" {
  count = local.aurora ? 1 : 0

  cluster_identifier = local.d.identifier
  engine             = "aurora-postgresql"
  engine_mode        = "provisioned"
  engine_version     = local.d.version
  storage_encrypted  = true
  kms_key_id         = local.key_arn

  database_name                       = local.d.db_name
  master_username                     = "app_admin"
  manage_master_user_password         = true
  iam_database_authentication_enabled = true

  db_subnet_group_name            = aws_db_subnet_group.this.name
  vpc_security_group_ids          = [aws_security_group.this.id]
  db_cluster_parameter_group_name = aws_rds_cluster_parameter_group.this[0].name

  deletion_protection       = local.d.deletion_protection
  backup_retention_period   = local.d.backup_retention_days
  skip_final_snapshot       = !local.d.final_snapshot
  final_snapshot_identifier = local.d.final_snapshot ? "${local.d.identifier}-final" : null
  copy_tags_to_snapshot     = true
  apply_immediately         = !local.d.protected
  tags                      = local.tags

  database_insights_mode                = local.advanced ? "advanced" : null
  performance_insights_enabled          = local.advanced
  performance_insights_retention_period = local.advanced ? 465 : null
  performance_insights_kms_key_id       = local.advanced ? local.key_arn : null

  serverlessv2_scaling_configuration {
    min_capacity = local.d.acu.min
    max_capacity = local.d.acu.max
    # Only a zero floor pauses; an hour idle before it does.
    seconds_until_auto_pause = local.d.acu.min == 0 ? 3600 : null
  }

  lifecycle {
    prevent_destroy = true
  }
}

# The writer, plus readers in other AZs: one when multi_az (Aurora's
# standby), more when the scale asks for readers.
resource "aws_rds_cluster_instance" "this" {
  for_each = local.aurora ? toset(local.aurora_instances) : toset([])

  identifier          = replace(local.d.identifier, "/-rds$/", "-${each.key}-rds")
  cluster_identifier  = aws_rds_cluster.this[0].id
  instance_class      = "db.serverless"
  engine              = aws_rds_cluster.this[0].engine
  engine_version      = aws_rds_cluster.this[0].engine_version
  publicly_accessible = false
  promotion_tier      = each.key == "writer" ? 0 : 1
  monitoring_interval = local.d.monitoring_seconds
  monitoring_role_arn = local.monitoring_role_arn
  tags                = var.tags
}
