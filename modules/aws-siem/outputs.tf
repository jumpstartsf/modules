output "webhook_url" {
  description = "Where the client's GitHub App sends its events."
  value       = aws_lambda_function_url.webhook.function_url
}

output "search_role_arn" {
  description = "The role Jumpstart's app asks for person search through."
  value       = aws_iam_role.app.arn
}

output "functions" {
  description = "Lambda functions, by what they do."
  value       = merge({ for k, f in aws_lambda_function.this : k => f.function_name }, { webhook = aws_lambda_function.webhook.function_name })
}

output "table" {
  value = aws_dynamodb_table.this.name
}
