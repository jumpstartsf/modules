# ---- Accounts the client already had (docs/existing-setup.md) ---------------------
# An environment with an account_id runs in that account. It keeps its name,
# email, tags and unit, and gets CI's roles and the workload boundary. With
# guardrails: true it moves to the Adopted unit, where Jumpstart's SCPs apply.

locals {
  adopted_ou = try(var.aws.adopted_ou, "Adopted")
  adopted    = { for k, a in var.aws.accounts : k => a if try(a.account_id, null) != null }
  live_accounts = { for a in data.aws_organizations_organization.current.accounts : a.id => a
  if a.status == "ACTIVE" && a.id != data.aws_organizations_organization.current.master_account_id }
}

resource "aws_organizations_account" "adopted" {
  for_each = local.adopted

  name  = try(local.live_accounts[each.value.account_id].name, each.value.name)
  email = try(local.live_accounts[each.value.account_id].email, each.value.email)
  # null: the unit it is in.
  parent_id = each.value.guardrails ? local.ou_ids[each.value.ou] : null

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [name, email, role_name, iam_user_access_to_billing, close_on_deletion, tags, tags_all]

    precondition {
      condition     = contains(keys(local.live_accounts), each.value.account_id)
      error_message = "Account ${each.value.account_id} (${each.value.scope}) must be an active member account of this organization. Invite it first at https://console.aws.amazon.com/organizations/v2/home/accounts/add/invite. The management account can't be an environment, because guardrails never apply to it."
    }
  }
}

check "adopted_guardrails" {
  assert {
    condition     = alltrue([for a in local.adopted : a.guardrails])
    error_message = "Jumpstart's guardrails don't cover ${join(", ", sort([for a in local.adopted : a.scope if !a.guardrails]))} yet, which runs in an account you already had. Set guardrails: true on the environment in a pull request of its own: the comment there says what they would block (docs/existing-setup.md)."
  }
}

# ---- CI roles and the workload boundary --------------------------------------------
# A StackSet per account, on that account alone and never on accounts added
# later: automatic deployment ignores the account filter. It targets the root, so
# moving the account changes nothing here.

locals {
  adopted_templates = { for k, a in local.adopted : k => {
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Jumpstart in the ${a.scope} account: CI roles and the workload permissions boundary"
    Resources                = merge(local.boundary_template.Resources, try(local.ci_templates[a.scope].Resources, {}))
  } }
}

resource "aws_cloudformation_stack_set" "adopted" {
  for_each         = local.adopted
  name             = "aws-${each.value.scope}-adopted-stackset"
  description      = "Jumpstart CI roles and permissions boundary for the ${each.value.scope} account."
  permission_model = "SERVICE_MANAGED"
  capabilities     = ["CAPABILITY_NAMED_IAM"]
  template_body    = jsonencode(local.adopted_templates[each.key])
  tags             = var.tags

  auto_deployment {
    enabled = false
  }

  lifecycle {
    ignore_changes = [administration_role_arn]
  }

  depends_on = [aws_organizations_organization.this]
}

resource "aws_cloudformation_stack_set_instance" "adopted" {
  for_each                  = local.adopted
  stack_set_name            = aws_cloudformation_stack_set.adopted[each.key].name
  stack_set_instance_region = var.aws.primary_region

  deployment_targets {
    organizational_unit_ids = [aws_organizations_organization.this.roots[0].id]
    account_filter_type     = "INTERSECTION"
    accounts                = [aws_organizations_account.adopted[each.key].id]
  }
}

# ---- Jumpstart's monitoring (monitoring.tf) ----------------------------------------

locals {
  monitoring_adopted = local.monitoring == null ? [] : sort([for a in local.adopted : a.account_id if a.account_id != local.monitoring.hub_account_id])
}

resource "aws_cloudformation_stack_set" "monitoring_adopted" {
  count            = length(local.monitoring_adopted) > 0 ? 1 : 0
  name             = "${local.monitoring.stackset}-adopted"
  description      = "Jumpstart monitoring, in accounts that were there before Jumpstart."
  permission_model = "SERVICE_MANAGED"
  capabilities     = ["CAPABILITY_NAMED_IAM"]
  template_body    = jsonencode(local.monitoring_template)
  tags             = var.tags

  auto_deployment {
    enabled = false
  }

  lifecycle {
    ignore_changes = [administration_role_arn]
  }

  depends_on = [aws_organizations_organization.this]
}

# One per account, so adding an account leaves the others alone.
resource "aws_cloudformation_stack_set_instance" "monitoring_adopted" {
  for_each                  = toset(local.monitoring_adopted)
  stack_set_name            = aws_cloudformation_stack_set.monitoring_adopted[0].name
  stack_set_instance_region = var.aws.primary_region

  deployment_targets {
    organizational_unit_ids = [aws_organizations_organization.this.roots[0].id]
    account_filter_type     = "INTERSECTION"
    accounts                = [each.value]
  }

  depends_on = [aws_organizations_account.adopted]
}

resource "aws_cloudformation_stack_instances" "monitoring_adopted_regions" {
  for_each       = length(local.monitoring_other_regions) == 0 ? toset([]) : toset(local.monitoring_adopted)
  stack_set_name = aws_cloudformation_stack_set.monitoring_adopted[0].name
  regions        = local.monitoring_other_regions

  deployment_targets {
    organizational_unit_ids = [aws_organizations_organization.this.roots[0].id]
    account_filter_type     = "INTERSECTION"
    accounts                = [each.value]
  }

  operation_preferences {
    region_concurrency_type = "PARALLEL"
  }

  depends_on = [aws_cloudformation_stack_set_instance.monitoring_adopted]
}
