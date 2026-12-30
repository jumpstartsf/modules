output "archive_bucket" {
  value = aws_s3_bucket.this["archive"].id
}

output "network_bucket" {
  description = "Pass to aws-ecs-platform access_logs_bucket, and use as the flow log destination (prefix flow/)."
  value       = aws_s3_bucket.this["network"].id
}

output "trail_arn" {
  description = "Null when logs.org_trail is false."
  value       = local.org_trail ? one(aws_cloudtrail.org[*].arn) : null
}

output "mgmt_trail_arn" {
  description = "The trail that covers the management account: the organization's, or its own. Null without either."
  value       = one(aws_cloudtrail.org[*].arn)
}

output "evidence_bucket" {
  description = "The SOC 2 evidence locker, or null when it is off."
  value       = try(aws_s3_bucket.this["evidence"].id, null)
}

output "evidence_role_arn" {
  description = "The role the nightly workflow writes snapshots with, or null."
  value       = one(aws_iam_role.evidence[*].arn)
}

output "evidence_reader_role_arn" {
  description = "The role the auditor export reads snapshots with, or null."
  value       = one(aws_iam_role.evidence_reader[*].arn)
}

output "siem" {
  description = "The SIEM add-on's webhook URL, functions, table and the role Jumpstart's app searches through, or null when it is off."
  value       = one(module.siem[*])
}
