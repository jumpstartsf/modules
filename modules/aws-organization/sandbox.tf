# ---- Sandbox accounts (docs/sandbox.md) ----------------------------------------
# features.sandbox: one account per person in the Sandbox OU, each with a
# monthly budget held here in the management account. Budgets only send
# emails; nothing stops spending.
#
# The config lists everyone. An account is made for each active person and
# never removed: an inactive person's existing account stays, and nobody is
# assigned to it.

data "aws_organizations_organization" "current" {}

locals {
  # Root addresses of open accounts, to tell an inactive person who has an
  # account (keep it) from one who never did (don't make one).
  sandbox_existing = [for a in data.aws_organizations_organization.current.accounts : lower(a.email) if a.status == "ACTIVE"]
  sandbox_accounts = { for k, a in var.aws.sandbox.accounts : k => a if a.active || contains(local.sandbox_existing, lower(a.email)) }

  # The OU stays while accounts are in it, even with the feature off.
  sandbox_ou = length(local.sandbox_accounts) > 0 || contains(var.aws.top_ous, var.aws.sandbox.ou) ? [var.aws.sandbox.ou] : []
  top_ous    = setunion(var.aws.top_ous, local.sandbox_ou)
}

resource "aws_organizations_account" "sandbox" {
  for_each = local.sandbox_accounts

  name                       = each.value.name
  email                      = each.value.email
  parent_id                  = local.ou_ids[var.aws.sandbox.ou]
  role_name                  = "OrganizationAccountAccessRole"
  iam_user_access_to_billing = "DENY"
  close_on_deletion          = false
  tags                       = merge(var.tags, { env = "sandbox", owner = each.value.owner })

  lifecycle {
    # As for every account: a closed one takes 90 days to go, and its email
    # can never be reused.
    prevent_destroy = true
    ignore_changes  = [role_name, iam_user_access_to_billing]
  }
}

# ---- Workload boundary ---------------------------------------------------------
# Its own instance of the boundary StackSet: adding an OU to an instance
# replaces it, which would take the boundary out of every other account first.

resource "aws_cloudformation_stack_set_instance" "boundary_sandbox" {
  count                     = length(local.sandbox_ou)
  stack_set_name            = aws_cloudformation_stack_set.boundary.name
  stack_set_instance_region = var.aws.primary_region

  deployment_targets {
    organizational_unit_ids = [local.ou_ids[var.aws.sandbox.ou]]
  }

  # StackSets runs one operation at a time, and the first run should reach
  # every account made with it.
  depends_on = [aws_cloudformation_stack_set_instance.boundary, aws_organizations_account.sandbox]
}

# The StackSet reaches an account added later within minutes, and aws-sso, which
# runs next, can't assign a permission set until the boundary is there. One
# wait per account, so a new person never replaces another's.
resource "time_sleep" "sandbox_boundary" {
  for_each        = aws_organizations_account.sandbox
  create_duration = "5m"
  depends_on      = [aws_cloudformation_stack_set_instance.boundary_sandbox]
}

# ---- SCP -----------------------------------------------------------------------

resource "aws_organizations_policy" "sandbox" {
  count       = length(local.sandbox_ou)
  name        = var.aws.sandbox.scp
  description = "Jumpstart: sandbox accounts join no other network, and keep their cleanup role."
  type        = "SERVICE_CONTROL_POLICY"
  content = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # Experiments stay apart from the environments' networks and offices.
        Sid    = "DenyJoiningOtherNetworks"
        Effect = "Deny"
        Action = [
          "directconnect:Create*",
          "ec2:AcceptTransitGatewayVpcAttachment", "ec2:AcceptVpcPeeringConnection",
          "ec2:CreateTransitGatewayVpcAttachment", "ec2:CreateVpcPeeringConnection", "ec2:CreateVpnConnection",
          "ram:AcceptResourceShareInvitation",
        ]
        Resource = "*"
      },
      {
        # The cleanup role is an administrator. An owner who could edit it, by
        # way of a role of their own, could make themselves one.
        Sid    = "ProtectCleanupRole"
        Effect = "Deny"
        Action = [
          "iam:AttachRolePolicy", "iam:CreateRole", "iam:DeleteRole", "iam:DeleteRolePermissionsBoundary", "iam:DeleteRolePolicy",
          "iam:DetachRolePolicy", "iam:PutRolePermissionsBoundary", "iam:PutRolePolicy", "iam:TagRole",
          "iam:UntagRole", "iam:UpdateAssumeRolePolicy", "iam:UpdateRole", "iam:UpdateRoleDescription",
        ]
        Resource  = "arn:aws:iam::*:role/aws-sandbox-cleanup-role"
        Condition = { ArnNotLike = { "aws:PrincipalArn" = "arn:aws:iam::*:role/stacksets-exec-*" } }
      },
    ]
  })
  tags = var.tags
}

resource "aws_organizations_policy_attachment" "sandbox" {
  count     = length(local.sandbox_ou)
  policy_id = aws_organizations_policy.sandbox[0].id
  target_id = local.ou_ids[var.aws.sandbox.ou]
}

# ---- Budgets -------------------------------------------------------------------
# One per account, former owners' too: what someone left running still bills.
# Budgets without actions cost nothing.

resource "aws_budgets_budget" "sandbox" {
  for_each = local.sandbox_accounts

  name         = each.value.budget.name
  budget_type  = "COST"
  limit_amount = format("%.2f", each.value.budget.limit_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  cost_filter {
    name   = "LinkedAccount"
    values = [aws_organizations_account.sandbox[each.key].id]
  }

  # Count what was used. With credits included, an org living on AWS credits
  # would never reach a budget.
  cost_types {
    include_credit = false
    include_refund = false
  }

  # Early warnings to the person; at the limit, the admins hear too.
  dynamic "notification" {
    for_each = toset(each.value.active ? [for p in var.aws.sandbox.alert_percents : tostring(p)] : [])
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = tonumber(notification.value)
      threshold_type             = "PERCENTAGE"
      notification_type          = "ACTUAL"
      subscriber_email_addresses = [each.value.owner]
    }
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = concat(each.value.active ? [each.value.owner] : [], [var.aws.sandbox.admin_email])
  }

  tags = merge(var.tags, { env = "sandbox", owner = each.value.owner })
}

# ---- Cleanup -------------------------------------------------------------------
# The starter's sandbox-cleanup.yml runs every night: reusable-workflows'
# sandbox-cleanup lists each account's resources, warns the owner and deletes
# what is past its days (docs/sandbox.md). It signs in to each account directly
# with GitHub OIDC, as CI does everywhere else, from main's infra jobs only.

locals {
  sandbox_cleanup = length(local.sandbox_ou) == 0 ? null : var.aws.sandbox.cleanup
}

resource "aws_cloudformation_stack_set" "sandbox_cleanup" {
  count            = local.sandbox_cleanup == null ? 0 : 1
  name             = local.sandbox_cleanup.stackset
  description      = "Jumpstart: the role that deletes old resources in sandbox accounts."
  permission_model = "SERVICE_MANAGED"
  capabilities     = ["CAPABILITY_NAMED_IAM"]
  tags             = var.tags

  template_body = jsonencode({
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Jumpstart sandbox cleanup: GitHub OIDC provider and the cleanup role"
    Resources = {
      GitHubOidc = {
        Type = "AWS::IAM::OIDCProvider"
        Properties = {
          Url          = "https://${local.github_oidc}"
          ClientIdList = ["sts.amazonaws.com"]
        }
      }
      CleanupRole = {
        Type = "AWS::IAM::Role"
        Properties = {
          RoleName    = local.sandbox_cleanup.role
          Description = "Deletes old resources from GitHub Actions, from main only. Managed by Jumpstart; do not edit."
          AssumeRolePolicyDocument = {
            Version = "2012-10-17"
            Statement = [{
              Effect    = "Allow"
              Action    = "sts:AssumeRoleWithWebIdentity"
              Principal = { Federated = { Ref = "GitHubOidc" } }
              Condition = { StringEquals = {
                "${local.github_oidc}:aud" = "sts.amazonaws.com"
                "${local.github_oidc}:sub" = local.sandbox_cleanup.subjects
              } }
            }]
          }
          # It deletes any kind of resource, so it needs every service.
          ManagedPolicyArns  = ["arn:aws:iam::aws:policy/AdministratorAccess"]
          MaxSessionDuration = 3600
        }
      }
    }
  })

  auto_deployment {
    enabled                          = true
    retain_stacks_on_account_removal = false
  }

  lifecycle {
    ignore_changes = [administration_role_arn]
  }

  depends_on = [aws_organizations_organization.this]
}

resource "aws_cloudformation_stack_set_instance" "sandbox_cleanup" {
  count                     = local.sandbox_cleanup == null ? 0 : 1
  stack_set_name            = aws_cloudformation_stack_set.sandbox_cleanup[0].name
  stack_set_instance_region = var.aws.primary_region

  deployment_targets {
    organizational_unit_ids = [local.ou_ids[var.aws.sandbox.ou]]
  }

  depends_on = [aws_organizations_account.sandbox]
}

# In the management account: finds the sandbox accounts, reads what they have
# spent, and keeps when each resource was first seen.
resource "aws_iam_role" "sandbox_cleanup" {
  count                = local.sandbox_cleanup == null ? 0 : 1
  name                 = local.sandbox_cleanup.mgmt_role
  description          = "The sandbox cleanup's record, from GitHub Actions on main only."
  max_session_duration = 3600
  tags                 = var.tags

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "sts:AssumeRoleWithWebIdentity"
      # Made by the bootstrap stack.
      Principal = { Federated = "arn:aws:iam::${aws_organizations_organization.this.master_account_id}:oidc-provider/${local.github_oidc}" }
      Condition = { StringEquals = {
        "${local.github_oidc}:aud" = "sts.amazonaws.com"
        "${local.github_oidc}:sub" = local.sandbox_cleanup.subjects
      } }
    }]
  })
}

resource "aws_iam_role_policy" "sandbox_cleanup" {
  count = local.sandbox_cleanup == null ? 0 : 1
  name  = "sandbox-cleanup-record"
  role  = aws_iam_role.sandbox_cleanup[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "FindSandboxes"
        Effect   = "Allow"
        Action   = ["organizations:ListAccounts"]
        Resource = "*"
      },
      {
        Sid      = "ReadSpend"
        Effect   = "Allow"
        Action   = ["budgets:ViewBudget"]
        Resource = "arn:aws:budgets::${aws_organizations_organization.this.master_account_id}:budget/aws-sandbox-*"
      },
      {
        Sid      = "KeepRecord"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "arn:aws:s3:::${local.sandbox_state_bucket}/${local.sandbox_cleanup.state_prefix}*"
      },
      {
        # So a record that doesn't exist yet reads as missing, not denied.
        Sid       = "ListRecord"
        Effect    = "Allow"
        Action    = ["s3:ListBucket"]
        Resource  = "arn:aws:s3:::${local.sandbox_state_bucket}"
        Condition = { StringLike = { "s3:prefix" = ["${local.sandbox_cleanup.state_prefix}*"] } }
      },
    ]
  })
}

locals {
  sandbox_state_bucket = format(var.aws.state_bucket_format, aws_organizations_organization.this.master_account_id)
}
