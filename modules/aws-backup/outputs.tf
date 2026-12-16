output "vault_arn" {
  description = "Pass to other envs' copy_to when this vault receives copies."
  value       = local.vault_arn
}

output "vault_name" {
  value = local.vault_name
}

output "plan_id" {
  value = try(aws_backup_plan.this[0].id, null)
}
