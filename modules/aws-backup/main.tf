# AWS Backup for one environment, or a vault that only receives copies.
#
#   env vault + plan    each protected env: daily and monthly backups of
#                       everything tagged backup=jumpstart, kept in its own
#                       vault, optionally copied on.
#   air-gapped vault    the backup account (enterprise): compliance-locked,
#                       so no one, root included, deletes a copy early.
#   second-region vault a copy outside the primary region (copy_region).
#
# Cross-account copies of RDS need the database's own KMS key shared with
# the backup account (aws-postgres key_user_account_ids), and the management
# account must turn cross-account backup on (aws-organization does).

locals {
  standard   = var.vault.kind == "standard"
  vault_arn  = local.standard ? aws_backup_vault.this[0].arn : aws_backup_logically_air_gapped_vault.this[0].arn
  vault_name = var.vault.name
  has_plan   = var.plan != null
}

# ---- Vault -------------------------------------------------------------------

resource "aws_kms_key" "vault" {
  count                   = local.standard ? 1 : 0
  description             = "Backup vault ${var.vault.name}"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  tags                    = var.tags
}

resource "aws_kms_alias" "vault" {
  count         = local.standard && var.vault.key_alias != null ? 1 : 0
  name          = var.vault.key_alias
  target_key_id = aws_kms_key.vault[0].key_id
}

resource "aws_backup_vault" "this" {
  count       = local.standard ? 1 : 0
  name        = var.vault.name
  kms_key_arn = aws_kms_key.vault[0].arn
  tags        = var.tags

  lifecycle {
    prevent_destroy = true
  }
}

# GOVERNANCE: deletions need a special permission, and the lock can be
# lifted. COMPLIANCE: after 3 days the lock is permanent; nobody can shorten
# retention or delete a recovery point early.
resource "aws_backup_vault_lock_configuration" "this" {
  count               = local.standard && var.vault.lock != null ? 1 : 0
  backup_vault_name   = aws_backup_vault.this[0].name
  min_retention_days  = var.vault.min_days
  max_retention_days  = var.vault.max_days
  changeable_for_days = var.vault.lock == "COMPLIANCE" ? 3 : null
}

resource "aws_backup_logically_air_gapped_vault" "this" {
  count              = local.standard ? 0 : 1
  name               = var.vault.name
  min_retention_days = var.vault.min_days
  max_retention_days = var.vault.max_days
  tags               = var.tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_backup_vault_policy" "this" {
  count             = var.accept_org_copies ? 1 : 0
  backup_vault_name = local.vault_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "CopyInFromTheOrg"
      Effect    = "Allow"
      Principal = { AWS = "*" }
      Action    = "backup:CopyIntoBackupVault"
      Resource  = "*"
      Condition = { StringEquals = { "aws:PrincipalOrgID" = var.org_id } }
    }]
  })

  depends_on = [aws_backup_vault.this, aws_backup_logically_air_gapped_vault.this]
}

# ---- Plan ----------------------------------------------------------------------

resource "aws_iam_role" "backup" {
  count = local.has_plan ? 1 : 0
  name  = var.plan.role
  tags  = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "backup.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "backup" {
  for_each = local.has_plan ? toset([
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup",
    "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForRestores",
  ]) : toset([])
  role       = aws_iam_role.backup[0].name
  policy_arn = each.value
}

resource "aws_backup_plan" "this" {
  count = local.has_plan ? 1 : 0
  name  = var.plan.plan
  tags  = var.tags

  # Daily at 05:00 UTC, kept daily_days.
  rule {
    rule_name         = "daily"
    target_vault_name = local.vault_name
    schedule          = "cron(0 5 * * ? *)"
    start_window      = 60
    completion_window = 360

    lifecycle {
      delete_after = var.plan.daily_days
    }

    dynamic "copy_action" {
      for_each = toset(var.copy_to)
      content {
        destination_vault_arn = copy_action.value
        lifecycle {
          delete_after = var.plan.daily_days
        }
      }
    }
  }

  # The 1st of each month, kept monthly_days.
  rule {
    rule_name         = "monthly"
    target_vault_name = local.vault_name
    schedule          = "cron(0 5 1 * ? *)"
    start_window      = 60
    completion_window = 360

    lifecycle {
      delete_after = var.plan.monthly_days
    }

    dynamic "copy_action" {
      for_each = toset(var.copy_to)
      content {
        destination_vault_arn = copy_action.value
        lifecycle {
          delete_after = var.plan.monthly_days
        }
      }
    }
  }

  depends_on = [aws_backup_vault.this, aws_backup_logically_air_gapped_vault.this]
}

# Everything in this account tagged backup=jumpstart. aws-postgres tags
# protected databases when the scale has a backup plan.
resource "aws_backup_selection" "this" {
  count        = local.has_plan ? 1 : 0
  name         = var.plan.selection
  plan_id      = aws_backup_plan.this[0].id
  iam_role_arn = aws_iam_role.backup[0].arn

  selection_tag {
    type  = "STRINGEQUALS"
    key   = var.plan.selection_tag.key
    value = var.plan.selection_tag.value
  }
}

# ---- Restore testing -----------------------------------------------------------
# On the 2nd of each month, restore the latest recovery point of each
# database into its own subnets, check it comes up, then delete it.

resource "aws_backup_restore_testing_plan" "this" {
  count               = local.has_plan && try(var.plan.restore_testing, false) ? 1 : 0
  name                = var.plan.restore_test_plan
  schedule_expression = "cron(0 7 2 * ? *)"
  tags                = var.tags

  recovery_point_selection {
    algorithm             = "LATEST_WITHIN_WINDOW"
    include_vaults        = [local.vault_arn]
    recovery_point_types  = ["SNAPSHOT"]
    selection_window_days = 7
  }
}

resource "aws_backup_restore_testing_selection" "this" {
  for_each                   = local.has_plan && try(var.plan.restore_testing, false) ? var.restore_tests : {}
  name                       = each.key
  restore_testing_plan_name  = aws_backup_restore_testing_plan.this[0].name
  protected_resource_type    = each.value.resource_type
  iam_role_arn               = aws_iam_role.backup[0].arn
  protected_resource_arns    = [each.value.resource_arn]
  restore_metadata_overrides = each.value.metadata
  validation_window_hours    = 1
}
