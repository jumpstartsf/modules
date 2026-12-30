output "organization_id" {
  value = aws_organizations_organization.this.id
}

output "management_account_id" {
  value = aws_organizations_organization.this.master_account_id
}

output "account_ids" {
  description = "Account key (as in config) to account ID, including the management account and people's sandbox accounts (sandbox-<name>)."
  value = merge(
    { for k, a in aws_organizations_account.this : k => a.id },
    { for k, a in aws_organizations_account.adopted : k => a.id },
    { for k, a in aws_organizations_account.sandbox : k => a.id },
    { for k, a in var.aws.accounts : k => aws_organizations_organization.this.master_account_id if !a.create },
  )
}

output "ci_stacksets" {
  description = "Scope to the StackSet that puts that scope's CI roles in its accounts."
  value       = { for k, s in aws_cloudformation_stack_set.ci : k => s.name }
}

output "ci_apply_subjects" {
  description = "Scope to the GitHub OIDC subjects its accounts' apply role trusts, as written into the StackSet."
  value       = { for scope, s in local.ci_stacksets : scope => local.ci_trust["${scope}/apply"].Statement[0].Condition.StringLike["${local.github_oidc}:sub"] }
}

output "ci_role_arns" {
  description = "Account key to the plan and apply role ARNs GitHub Actions signs in to there."
  value = { for k, id in merge(
    { for k, a in aws_organizations_account.this : k => a.id },
    { for k, a in aws_organizations_account.adopted : k => a.id },
    { for k, a in var.aws.accounts : k => aws_organizations_organization.this.master_account_id if !a.create },
    ) : k => {
    plan  = "arn:aws:iam::${id}:role/${var.ci.accounts[k].plan_role}"
    apply = "arn:aws:iam::${id}:role/${var.ci.accounts[k].apply_role}"
  } if var.ci != null }
}

output "adopted_accounts" {
  description = "Account key to the ID of each environment's account that was there before Jumpstart, for the stack to import. An ID that isn't in the organization is left out, and fails the account's own check."
  value       = { for k, a in local.adopted : k => a.account_id if contains(keys(local.live_accounts), a.account_id) }
}

output "ou_ids" {
  value = local.ou_ids
}

output "scp_bytes" {
  description = "Size of each SCP and RCP; AWS rejects any over 5,120 bytes."
  value = merge(
    { baseline = length(aws_organizations_policy.baseline.content) },
    { for k, p in aws_organizations_policy.protected : "protected-${k}" => length(p.content) },
    { for p in aws_organizations_policy.suspended : "suspended" => length(p.content) },
    { for p in aws_organizations_policy.sandbox : "sandbox" => length(p.content) },
    { for p in aws_organizations_policy.data_perimeter : "data-perimeter-rcp" => length(p.content) },
  )
}

output "monitoring" {
  description = "Jumpstart's monitoring access, or null when monitoring is off: the StackSet, the management account's read role, and the member-account role name."
  value = local.monitoring == null ? null : {
    stackset       = aws_cloudformation_stack_set.monitoring[0].name
    mgmt_role_arn  = aws_iam_role.monitoring_mgmt[0].arn
    member_role    = local.monitoring.role
    links_to_sink  = length(local.monitoring_sinks) > 0
    link_regions   = sort(keys(local.monitoring_sinks))
    regions        = concat([var.aws.primary_region], local.monitoring_other_regions)
    forwards       = sort(keys(local.monitoring.forward))
    template_bytes = length(aws_cloudformation_stack_set.monitoring[0].template_body)
  }
}

output "monitoring_template" {
  description = "The monitoring StackSet's CloudFormation template (JSON), or null. An account outside this org can deploy it as a plain stack."
  value       = local.monitoring == null ? null : jsonencode(local.monitoring_template)
}

output "sandbox" {
  description = "Each sandbox account: its owner, whether they can use it, and its monthly budget in USD."
  value = { for k, a in local.sandbox_accounts : k => {
    owner      = a.owner
    active     = a.active
    budget_usd = a.budget.limit_usd
  } }
}

output "sandbox_cleanup" {
  description = "The nightly cleanup's roles in the sandbox accounts and the management account, or null when nothing is deleted."
  value = local.sandbox_cleanup == null ? null : {
    role_name     = local.sandbox_cleanup.role
    mgmt_role_arn = aws_iam_role.sandbox_cleanup[0].arn
  }
}

output "root_signin" {
  description = "The root sign-in alert: its topic, who it emails and the regions it listens in. Null when it is off."
  value = local.root_signin == null ? null : {
    topic_arn = aws_sns_topic.root_signin[0].arn
    emails    = sort([for s in aws_sns_topic_subscription.root_signin : s.endpoint])
    regions   = sort(concat([local.root_signin.primary_region], keys(aws_cloudwatch_event_rule.root_signin_region)))
    jumpstart = length(aws_cloudwatch_event_target.root_signin_jumpstart) > 0
  }
}
