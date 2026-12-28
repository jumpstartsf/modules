output "network" {
  description = "The environment's network, for a stack of your own: vpc_id, vpc_cidr and the public, task, private and data subnets. Null until something needs it."
  value       = one(module.network[*])
}

output "urls" {
  description = "Service name to its address."
  value       = { for n, s in local.services : n => "https://${s.host}" }
}

output "alerts_topic_arn" {
  description = "Subscribe whoever is on call to this topic. Null when the scale has no alarms."
  value       = one(module.platform[*].alerts_topic_arn)
}

output "services" {
  description = "Service name to its ECS service, image registry and roles."
  value = { for n, m in module.service : n => {
    name            = m.service_name
    image_registry  = m.ecr_repository_url
    deploy_role_arn = m.deploy_role_arn
    task_role_arn   = m.task_role_arn
    priority        = local.priorities[n]
  } }
}

output "databases" {
  description = "Database name to its host, reader host and password secret."
  value = { for n, m in module.postgres : n => {
    identifier  = m.identifier
    host        = m.connection.host
    reader_host = m.reader_host
    secret_arn  = m.connection.secret_arn
  } }
}

output "caches" {
  description = "Cache name to its identifier and the secret that holds REDIS_URL."
  value       = { for n, m in module.redis : n => { identifier = m.identifier, secret_arn = m.connection.secret_arn } }
}

output "backup_vault" {
  description = "The environment's backup vault, or null."
  value       = one(module.backup[*].vault_name)
}
