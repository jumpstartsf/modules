output "cluster_arn" {
  value = aws_ecs_cluster.this.arn
}

output "cluster_name" {
  value = aws_ecs_cluster.this.name
}

output "https_listener_arn" {
  value = aws_lb_listener.https.arn
}

output "alb_security_group_id" {
  value = aws_security_group.alb.id
}

output "alb_dns_name" {
  description = "Point each service's DNS record (proxied in Cloudflare) at this."
  value       = aws_lb.this.dns_name
}

output "github_oidc_provider_arn" {
  description = "GitHub's OIDC provider in this account, which service deploy roles trust."
  value       = try(aws_iam_openid_connect_provider.github[0].arn, "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/token.actions.githubusercontent.com")
}

output "alb_arn_suffix" {
  description = "For CloudWatch alarms and request-count scaling."
  value       = aws_lb.this.arn_suffix
}

output "alerts_topic_arn" {
  value = try(aws_sns_topic.alerts[0].arn, null)
}

output "deploy_infra_role_arn" {
  description = "The role ECS uses to shift traffic in blue-green and canary deploys, or null."
  value       = try(aws_iam_role.deploy_infra[0].arn, null)
}
