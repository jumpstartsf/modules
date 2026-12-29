output "sink_arns" {
  description = "Region to OAM sink ARN: a client's monitoring.sink_arn is the one in its primary region."
  value       = { for r, s in aws_oam_sink.this : r => s.arn }
}

output "event_bus_arn" {
  description = "Each client's monitoring.event_bus_arn."
  value       = aws_cloudwatch_event_bus.this.arn
}

output "reader_role_arn" {
  description = "The role Jumpstart's people and agents use; every client's read role trusts it."
  value       = aws_iam_role.reader.arn
}

output "alerts_topic_arn" {
  description = "Pages for client alarms, high GuardDuty findings and Health issues; monitoring_hub.alert_emails are subscribed."
  value       = aws_sns_topic.alerts.arn
}

output "clients" {
  description = "Per client: the external ID to pass when assuming its roles, and the role names to assume."
  value = { for k, c in var.hub.clients : k => {
    org_id      = c.org_id
    external_id = c.external_id
    roles       = var.hub.client_roles
  } }
}

output "console" {
  description = "For Jumpstart's console, or null when monitoring_hub.console is off: the role it signs in to, the reader role it assumes, and the topic whose messages it accepts."
  value = local.console == null ? null : {
    role_arn        = aws_iam_role.console[0].arn
    reader_role_arn = aws_iam_role.reader.arn
    topic_arn       = one(aws_sns_topic.console[*].arn)
    issuer          = local.console.issuer
    github_key_arn  = one(aws_kms_alias.github[*].arn)
    audience        = local.console.audience
    region          = data.aws_region.current.region
  }
}
