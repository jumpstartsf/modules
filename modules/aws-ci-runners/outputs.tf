output "connection_arn" {
  value = aws_codeconnections_connection.github.arn
}

output "connection_status" {
  description = "PENDING until someone completes the connection in the AWS console; then AVAILABLE."
  value       = aws_codeconnections_connection.github.connection_status
}

output "connection_console_url" {
  description = "Where to finish the connection (shared-ci account)."
  value       = "https://console.aws.amazon.com/codesuite/settings/connections?region=${local.region}"
}

output "labels" {
  description = "The runs-on label of each project, with the run ID and attempt still to fill in."
  value       = { for k, p in aws_codebuild_project.runner : k => "codebuild-${p.name}-$${{ github.run_id }}-$${{ github.run_attempt }}" }
}
