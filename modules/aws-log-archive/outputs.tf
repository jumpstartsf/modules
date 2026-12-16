output "archive_bucket" {
  value = aws_s3_bucket.this["archive"].id
}

output "network_bucket" {
  description = "Pass to aws-ecs-platform access_logs_bucket, and use as the flow log destination (prefix flow/)."
  value       = aws_s3_bucket.this["network"].id
}

output "trail_arn" {
  description = "Null when logs.org_trail is false."
  value       = one(aws_cloudtrail.org[*].arn)
}
