output "connection" {
  description = "Pass to aws-ecs-service as its database. The secret holds username and password, managed by RDS."
  value = {
    host              = local.rds ? aws_db_instance.this[0].address : aws_rds_cluster.this[0].endpoint
    port              = 5432
    name              = local.d.db_name
    secret_arn        = local.rds ? aws_db_instance.this[0].master_user_secret[0].secret_arn : aws_rds_cluster.this[0].master_user_secret[0].secret_arn
    security_group_id = aws_security_group.this.id
  }
}

output "identifier" {
  value = local.d.identifier
}

output "reader_host" {
  description = "Read-only endpoint, or null with no readers. Aurora's balances across its readers."
  value = (local.rds
    ? (local.d.readers > 0 ? aws_db_instance.replica[0].address : null)
  : (length(local.aurora_instances) > 1 ? aws_rds_cluster.this[0].reader_endpoint : null))
}

output "kms_key_arn" {
  description = "The database's own key (protected envs), or null."
  value       = local.key_arn
}

output "restore_test" {
  description = "For aws-backup's restore testing: the resource type and where a test restore must land."
  value = {
    resource_type = local.rds ? "RDS" : "Aurora"
    resource_arn  = local.rds ? aws_db_instance.this[0].arn : aws_rds_cluster.this[0].arn
    metadata = {
      dbsubnetgroupname   = aws_db_subnet_group.this.name
      vpcsecuritygroupids = jsonencode([aws_security_group.this.id])
    }
  }
}
