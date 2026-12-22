output "connection" {
  description = "Pass to aws-ecs-service as its cache. The secret holds the whole REDIS_URL."
  value = {
    port              = 6379
    secret_arn        = aws_secretsmanager_secret.url.arn
    security_group_id = aws_security_group.this.id
  }
  # A service started before the secret has a value would fail.
  depends_on = [aws_secretsmanager_secret_version.url]
}

output "identifier" {
  value = local.c.identifier
}
