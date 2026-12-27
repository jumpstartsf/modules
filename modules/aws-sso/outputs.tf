output "permission_set_arns" {
  value = { for k, ps in aws_ssoadmin_permission_set.this : k => ps.arn }
}

output "group_ids" {
  value = { for k, g in aws_identitystore_group.this : k => g.group_id }
}

output "identity_store_id" {
  value = local.identity_store_id
}

output "sandbox_assignments" {
  description = "Sandbox account key to the one person assigned to it."
  value       = { for k, a in aws_ssoadmin_account_assignment.sandbox : k => var.aws.sandbox.accounts[k].owner }
}

output "existing_users" {
  description = "People who had an AWS sign-in before Jumpstart, for the stack to import: email -> import ID. Empty without existing_setup."
  value = { for u in flatten(data.aws_identitystore_users.existing[*].users) : lower(u.user_name) => "${local.identity_store_id}/${u.user_id}"
  if contains(keys(var.aws.users), lower(u.user_name)) }
}
