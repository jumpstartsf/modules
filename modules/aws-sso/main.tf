# Who can sign in to AWS and what they can do: Identity Center users, access
# groups, permission sets and account assignments, from jumpstart.yaml. People
# sign in with Google.

data "aws_ssoadmin_instances" "this" {}

locals {
  instance_arn      = tolist(data.aws_ssoadmin_instances.this.arns)[0]
  identity_store_id = tolist(data.aws_ssoadmin_instances.this.identity_store_ids)[0]

  memberships = merge([
    for group, g in var.aws.groups : { for email in g.members : "${group}/${email}" => {
      group = group
      email = email
    } }
  ]...)

  managed_policies = merge([
    for ps_name, ps in var.aws.permission_sets : { for p in ps.policies : "${ps_name}/${p}" => {
      permission_set = ps_name
      arn            = "arn:aws:iam::aws:policy/${p}"
    } }
  ]...)
}

# ---- people and groups -----------------------------------------------------

resource "aws_identitystore_user" "this" {
  for_each          = var.aws.users
  identity_store_id = local.identity_store_id

  # Must match the person's Google email.
  user_name    = each.key
  display_name = "${each.value.given_name} ${each.value.family_name}"

  name {
    given_name  = each.value.given_name
    family_name = each.value.family_name
  }

  emails {
    value   = each.key
    primary = true
    type    = "work"
  }

  lifecycle {
    # What someone's profile already holds.
    ignore_changes = [
      addresses, locale, nickname, phone_numbers, preferred_language, profile_url, timezone, title, user_type,
    ]
  }
}

# People who had an AWS sign-in before Jumpstart, for the stack to import.
data "aws_identitystore_users" "existing" {
  count             = try(var.aws.existing, false) ? 1 : 0
  identity_store_id = local.identity_store_id
}

resource "aws_identitystore_group" "this" {
  for_each          = var.aws.groups
  identity_store_id = local.identity_store_id
  display_name      = each.key
  description       = each.value.description
}

resource "aws_identitystore_group_membership" "this" {
  for_each          = local.memberships
  identity_store_id = local.identity_store_id
  group_id          = aws_identitystore_group.this[each.value.group].group_id
  member_id         = aws_identitystore_user.this[each.value.email].user_id
}

# ---- permission sets ------------------------------------------------------

resource "aws_ssoadmin_permission_set" "this" {
  for_each         = var.aws.permission_sets
  instance_arn     = local.instance_arn
  name             = each.key
  description      = each.value.break_glass ? "Break-glass ${each.value.role} in ${each.value.scope}, granted only with an expiry" : "${each.value.role} in ${each.value.scope}"
  session_duration = each.value.session
  tags             = merge(var.tags, { env = each.value.scope })
}

resource "aws_ssoadmin_managed_policy_attachment" "this" {
  for_each           = local.managed_policies
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.value.permission_set].arn
  managed_policy_arn = each.value.arn
}

resource "aws_ssoadmin_permissions_boundary_attachment" "this" {
  for_each           = { for k, ps in var.aws.permission_sets : k => ps if ps.boundary }
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn

  permissions_boundary {
    # In every member account, from aws-organization.
    customer_managed_policy_reference {
      name = var.aws.boundary_policy
      path = "/"
    }
  }
}

# A permission set has one inline policy, so this holds everything a role adds.
resource "aws_ssoadmin_permission_set_inline_policy" "this" {
  for_each           = { for k, ps in var.aws.permission_sets : k => ps if ps.iam_with_boundary || try(ps.deny_secrets, false) }
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  inline_policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [for s in local.iam_with_boundary_statements : s if each.value.iam_with_boundary],
      [for s in local.deny_secrets_statements : s if try(each.value.deny_secrets, false)],
    )
  })
}

moved {
  from = aws_ssoadmin_permission_set_inline_policy.iam_with_boundary
  to   = aws_ssoadmin_permission_set_inline_policy.this
}

locals {
  # Escaped, so AWS fills in the account ID.
  boundary_arn = "arn:aws:iam::$${aws:PrincipalAccount}:policy/${var.aws.boundary_policy}"

  # Lets developers create roles and policies for their workloads, only under
  # /app/ and only with the boundary.
  iam_with_boundary_statements = [
    {
      Sid       = "CreateRolesOnlyWithBoundary"
      Effect    = "Allow"
      Action    = ["iam:CreateRole", "iam:PutRolePermissionsBoundary"]
      Resource  = "arn:aws:iam::*:role/app/*"
      Condition = { StringEquals = { "iam:PermissionsBoundary" = local.boundary_arn } }
    },
    {
      Sid    = "ManageAppRoles"
      Effect = "Allow"
      Action = [
        "iam:AttachRolePolicy", "iam:DeleteRole", "iam:DeleteRolePolicy", "iam:DetachRolePolicy",
        "iam:PassRole", "iam:PutRolePolicy", "iam:TagRole", "iam:UntagRole",
        "iam:UpdateAssumeRolePolicy", "iam:UpdateRole", "iam:UpdateRoleDescription",
      ]
      Resource = "arn:aws:iam::*:role/app/*"
    },
    {
      Sid    = "ManageAppPolicies"
      Effect = "Allow"
      Action = [
        "iam:CreatePolicy", "iam:CreatePolicyVersion", "iam:DeletePolicy",
        "iam:DeletePolicyVersion", "iam:SetDefaultPolicyVersion", "iam:TagPolicy", "iam:UntagPolicy",
      ]
      Resource = "arn:aws:iam::*:policy/app/*"
    },
    {
      Sid      = "ReadIam"
      Effect   = "Allow"
      Action   = ["iam:Get*", "iam:List*"]
      Resource = "*"
    },
  ]

  deny_secrets_statements = [{
    Sid    = "NoSecrets"
    Effect = "Deny"
    Action = [
      "secretsmanager:BatchGetSecretValue", "secretsmanager:GetSecretValue",
      "ssm:GetParameter", "ssm:GetParameterHistory", "ssm:GetParameters", "ssm:GetParametersByPath",
    ]
    Resource = "*"
  }]
}

# ---- assignments -----------------------------------------------------------

# A new account is assigned once aws-organization has created it.
resource "aws_ssoadmin_account_assignment" "this" {
  for_each           = { for k, a in var.aws.assignments : k => a if contains(keys(var.account_ids), a.account) }
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.value.permission_set].arn
  principal_id       = aws_identitystore_group.this[each.value.group].group_id
  principal_type     = "GROUP"
  target_id          = var.account_ids[each.value.account]
  target_type        = "AWS_ACCOUNT"

  # Attach the policies and boundary first.
  depends_on = [
    aws_ssoadmin_managed_policy_attachment.this,
    aws_ssoadmin_permissions_boundary_attachment.this,
    aws_ssoadmin_permission_set_inline_policy.this,
  ]
}

# Each person's own sandbox account, assigned only to them.
resource "aws_ssoadmin_account_assignment" "sandbox" {
  for_each           = { for k, a in var.aws.sandbox.accounts : k => a if a.active && contains(keys(var.account_ids), k) }
  instance_arn       = local.instance_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[var.aws.sandbox.permission_set].arn
  principal_id       = aws_identitystore_user.this[each.value.owner].user_id
  principal_type     = "USER"
  target_id          = var.account_ids[each.key]
  target_type        = "AWS_ACCOUNT"

  depends_on = [
    aws_ssoadmin_managed_policy_attachment.this,
    aws_ssoadmin_permissions_boundary_attachment.this,
    aws_ssoadmin_permission_set_inline_policy.this,
  ]
}
