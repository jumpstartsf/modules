output "group_ids" {
  description = "Group name to Workspace group ID."
  value       = { for k, g in googleworkspace_group.this : k => g.id }
}

output "user_ids" {
  description = "Email to Workspace user ID, suspended users included."
  value       = { for k, u in googleworkspace_user.this : k => u.id }
}

output "admin_assignments" {
  description = "<role>/<email> -> role assignment ID, for the Google admin roles Terraform manages."
  value       = { for k, a in googleworkspace_role_assignment.admin : k => a.id }
}

output "existing_users" {
  description = "People who had an account before Jumpstart, for the stack to import: email -> import ID. Empty without existing_setup."
  value       = { for email, u in local.existing_users : email => u.primary_email }
}
