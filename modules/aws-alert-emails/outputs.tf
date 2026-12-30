output "target" {
  description = "What an EventBridge rule's target points at: arn is the workflow, and role_arn the role that may start it."
  value       = { arn = aws_sfn_state_machine.this.arn, role_arn = aws_iam_role.start.arn }
  # The rule switches to the workflow only when both roles can do their part.
  depends_on = [aws_iam_role_policy.workflow, aws_iam_role_policy.start]
}

output "role_arn" {
  description = "The role that publishes to the topic, for the topic's policy."
  value       = aws_iam_role.workflow.arn
}
