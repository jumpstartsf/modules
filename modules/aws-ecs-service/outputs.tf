output "ecr_repository_url" {
  value = aws_ecr_repository.this.repository_url
}

output "service_name" {
  value = aws_ecs_service.this.name
}

output "deploy_role_arn" {
  description = "Set as the AWS role in the service repo's deploy workflow for this env."
  value       = aws_iam_role.deploy.arn
}

output "task_role_arn" {
  value = aws_iam_role.task.arn
}

output "host" {
  description = "The hostname the load balancer routes to this service. The environment's stack points it at the load balancer in Cloudflare."
  value       = var.service.host
}

output "release_pull_principals" {
  description = "Deploy roles (by ARN) that may copy release images out of this registry; empty outside the environment release images come from."
  value       = [for p in var.release_pullers : "arn:aws:iam::${p.account_id}:role/${p.deploy_role}"]
}
