# The AWS organization: its accounts and OUs, the guardrails (SCPs) that limit
# every account, and the boundary policy that limits what workloads can do.
# Apply it from the management account.

locals {
  ci_role_arn_pattern = "arn:aws:iam::*:role/${var.aws.ci_role_pattern}"
  # An organization that was there first keeps what it has on, and its accounts
  # stay out of Jumpstart's units and guardrails (docs/existing-setup.md).
  existing           = try(var.aws.existing, false)
  protected_ou_paths = { for e in var.aws.protected_envs : e => local.env_ous[e] if local.env_ous[e] != "Root" }
  env_ous            = { for e in var.aws.protected_envs : e => try(var.aws.accounts["${e}-workloads"].ou, "Workloads/${var.aws.scope_display[e]}") }
}

resource "aws_organizations_organization" "this" {
  feature_set = "ALL"
  enabled_policy_types = setunion(
    local.existing ? data.aws_organizations_organization.current.enabled_policy_types : [],
    ["SERVICE_CONTROL_POLICY"],
    var.aws.data_perimeter_rcp != null ? ["RESOURCE_CONTROL_POLICY"] : [],
  )
  aws_service_access_principals = setunion(local.existing ? data.aws_organizations_organization.current.aws_service_access_principals : [], var.aws.cross_account_backup ? ["backup.amazonaws.com"] : [], [
    "access-analyzer.amazonaws.com",
    "cloudtrail.amazonaws.com",
    "config.amazonaws.com",
    "guardduty.amazonaws.com",
    "ipam.amazonaws.com",
    "member.org.stacksets.cloudformation.amazonaws.com",
    "ram.amazonaws.com",
    "securityhub.amazonaws.com",
    "sso.amazonaws.com",
  ])

  lifecycle {
    prevent_destroy = true
  }
}

# In an existing organization, everything Jumpstart makes sits in one unit of its
# own.
resource "aws_organizations_organizational_unit" "jumpstart" {
  count     = local.existing ? 1 : 0
  name      = "Jumpstart"
  parent_id = aws_organizations_organization.this.roots[0].id
  tags      = var.tags
}

locals {
  # Where the units and the guardrails for every account start.
  root_id = local.existing ? aws_organizations_organizational_unit.jumpstart[0].id : aws_organizations_organization.this.roots[0].id
}

resource "aws_organizations_organizational_unit" "top" {
  for_each  = local.top_ous
  name      = each.key
  parent_id = local.root_id
  tags      = var.tags
}

resource "aws_organizations_organizational_unit" "child" {
  for_each  = var.aws.child_ous
  name      = each.value.name
  parent_id = aws_organizations_organizational_unit.top[each.value.parent].id
  tags      = var.tags
}

locals {
  ou_ids = merge(
    { Root = local.root_id },
    { for k, ou in aws_organizations_organizational_unit.top : k => ou.id },
    { for k, ou in aws_organizations_organizational_unit.child : k => ou.id },
  )
}

resource "aws_organizations_account" "this" {
  for_each = { for k, a in var.aws.accounts : k => a if a.create && try(a.account_id, null) == null }

  name                       = each.value.name
  email                      = each.value.email
  parent_id                  = local.ou_ids[each.value.ou]
  role_name                  = "OrganizationAccountAccessRole"
  iam_user_access_to_billing = "DENY"
  close_on_deletion          = false
  tags                       = merge(var.tags, { env = each.value.scope })

  lifecycle {
    # A closed account's email can never be reused, so closing one is a
    # decision for a person.
    prevent_destroy = true
    ignore_changes  = [role_name, iam_user_access_to_billing]
  }
}

# ---- SCPs ------------------------------------------------------------------
# They never apply to the management account. Keep each under 5,120 bytes.

resource "aws_organizations_policy" "baseline" {
  name        = var.aws.scp_names.baseline
  description = "Jumpstart guardrails for every member account."
  type        = "SERVICE_CONTROL_POLICY"
  content     = jsonencode(local.baseline_scp)
  tags        = var.tags
}

resource "aws_organizations_policy_attachment" "baseline" {
  policy_id = aws_organizations_policy.baseline.id
  target_id = local.root_id
}

resource "aws_organizations_policy" "protected" {
  for_each    = local.protected_ou_paths
  name        = var.aws.scp_names["protected-${each.key}"]
  description = "Jumpstart guardrails for the protected ${each.key} environment."
  type        = "SERVICE_CONTROL_POLICY"
  content     = jsonencode(local.protected_scp[each.key])
  tags        = var.tags
}

resource "aws_organizations_policy_attachment" "protected" {
  for_each  = local.protected_ou_paths
  policy_id = aws_organizations_policy.protected[each.key].id
  target_id = local.ou_ids[each.value]
}

resource "aws_organizations_policy" "suspended" {
  count       = var.aws.suspended_scp == null ? 0 : 1
  name        = var.aws.suspended_scp
  description = "Jumpstart: accounts in Suspended can do nothing."
  type        = "SERVICE_CONTROL_POLICY"
  content     = jsonencode(local.suspended_scp)
  tags        = var.tags
}

resource "aws_organizations_policy_attachment" "suspended" {
  count     = var.aws.suspended_scp == null ? 0 : 1
  policy_id = aws_organizations_policy.suspended[0].id
  target_id = local.ou_ids["Suspended"]
}

# ---- Data perimeter (RCP) ----------------------------------------------------
# Never applies to the management account. Keep it under 5,120 bytes.

resource "aws_organizations_policy" "data_perimeter" {
  count       = var.aws.data_perimeter_rcp == null ? 0 : 1
  name        = var.aws.data_perimeter_rcp
  description = "Jumpstart data perimeter: org resources answer only to the org."
  type        = "RESOURCE_CONTROL_POLICY"
  content     = jsonencode(local.data_perimeter_rcp)
  tags        = var.tags
}

resource "aws_organizations_policy_attachment" "data_perimeter" {
  count     = var.aws.data_perimeter_rcp == null ? 0 : 1
  policy_id = aws_organizations_policy.data_perimeter[0].id
  target_id = local.root_id
}

# ---- Cross-account backup ----------------------------------------------------
# Lets AWS Backup copy between accounts.

resource "aws_backup_global_settings" "this" {
  count = var.aws.cross_account_backup ? 1 : 0
  global_settings = {
    isCrossAccountBackupEnabled = "true"
  }
  depends_on = [aws_organizations_organization.this]
}

# ---- Workload boundary -----------------------------------------------------
# aws-org-workload-boundary-policy, in every member account, including ones
# added later. It limits developers' permission sets and the roles they create.

resource "aws_cloudformation_stack_set" "boundary" {
  name             = var.aws.boundary_stackset
  description      = "Jumpstart permissions boundary for humans and workload roles."
  permission_model = "SERVICE_MANAGED"
  capabilities     = ["CAPABILITY_NAMED_IAM"]
  template_body    = jsonencode(local.boundary_template)
  tags             = var.tags

  auto_deployment {
    enabled                          = true
    retain_stacks_on_account_removal = false
  }

  lifecycle {
    ignore_changes = [administration_role_arn]
  }

  depends_on = [aws_organizations_organization.this]
}

resource "aws_cloudformation_stack_set_instance" "boundary" {
  stack_set_name            = aws_cloudformation_stack_set.boundary.name
  stack_set_instance_region = var.aws.primary_region

  deployment_targets {
    # Includes child OUs. Sandbox and Adopted have their own (sandbox.tf,
    # adopted.tf).
    organizational_unit_ids = [for k in var.aws.top_ous : local.ou_ids[k] if !contains([var.aws.sandbox.ou, local.adopted_ou], k)]
  }
}
