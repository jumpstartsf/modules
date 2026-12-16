# Google identity: every person's account, the people groups (team-*), the
# access groups that AWS, GitHub and Cloudflare read, with their members, and
# Google admin roles held by team or by grant.
# Works on Google Workspace and on Cloud Identity Free (same Directory API).
#
# Never deletes a person: removing someone from config fails the plan
# (prevent_destroy). Offboard with status: suspended instead.

# ---- Custom schema ---------------------------------------------------------
# Holds each person's GitHub username, so GitHub team membership can follow
# Workspace without SAML or team sync.

resource "googleworkspace_schema" "jumpstart" {
  schema_name  = var.google.schema_name
  display_name = "Jumpstart"

  fields {
    field_name       = var.google.github_field
    display_name     = "GitHub username"
    field_type       = "STRING"
    read_access_type = "ADMINS_AND_SELF"
  }
}

# ---- Users -----------------------------------------------------------------
# The first password is random and never output. An admin resets it in the
# admin console and hands it over through a password manager; the person must
# change it at first sign-in. It still sits in state, so state stays locked to
# the CI roles.

resource "random_password" "initial" {
  for_each = var.google.users
  length   = 24
  special  = true
}

resource "googleworkspace_user" "this" {
  for_each = var.google.users

  primary_email                 = each.key
  password                      = random_password.initial[each.key].result
  change_password_at_next_login = true
  suspended                     = each.value.suspended

  name {
    given_name  = each.value.given_name
    family_name = each.value.family_name
  }

  dynamic "custom_schemas" {
    for_each = each.value.github == null ? [] : [each.value.github]
    content {
      schema_name = googleworkspace_schema.jumpstart.schema_name
      schema_values = {
        (var.google.github_field) = jsonencode(custom_schemas.value)
      }
    }
  }

  lifecycle {
    # Deleting a user deletes their mail and files after the restore window.
    prevent_destroy = true
    # People change their own password after the first sign-in, and set
    # their own recovery email and phone; Terraform never clears them.
    ignore_changes = [password, change_password_at_next_login, recovery_email, recovery_phone]
  }
}

# ---- Groups ----------------------------------------------------------------

resource "googleworkspace_group" "this" {
  for_each    = var.google.groups
  email       = each.value.email
  name        = each.key
  description = each.value.description
}

# Nobody joins a group by themselves, and nobody outside the domain is added:
# membership changes only through config.
resource "googleworkspace_group_settings" "this" {
  for_each               = var.google.groups
  email                  = googleworkspace_group.this[each.key].email
  who_can_join           = "INVITED_CAN_JOIN"
  allow_external_members = false
  who_can_leave_group    = "NONE_CAN_LEAVE"
  # Only a group that receives alerts (monitoring_hub.alert_emails) takes
  # mail from outside the domain; the rest keep Google's default.
  who_can_post_message = try(each.value.external_mail, false) ? "ANYONE_CAN_POST" : null

  lifecycle {
    # Google sets these itself after creation (en_US, OWNERS_AND_MANAGERS);
    # the provider's defaults would undo them on every plan.
    ignore_changes = [primary_language, who_can_assist_content]
  }
}

# Authoritative: anyone added by hand is removed on the next apply. Empty
# groups (break-glass admin with no grant) get no members resource.
resource "googleworkspace_group_members" "this" {
  for_each = { for k, g in var.google.groups : k => g if length(g.members) > 0 }
  group_id = googleworkspace_group.this[each.key].id

  dynamic "members" {
    for_each = toset(each.value.members)
    content {
      email = members.value
      role  = "MEMBER"
      type  = "USER"
    }
  }

  depends_on = [googleworkspace_user.this]
}

# ---- Admin roles -------------------------------------------------------------
# Google's prebuilt admin roles, looked up by name and assigned to one person
# at a time, from access.<team>.google and active google grants. Terraform
# only manages the assignments it made: the break-glass super admins and
# terraform@, set up by hand, are never touched. A role name Google doesn't
# know fails the plan here, before anything changes.

data "googleworkspace_role" "admin" {
  for_each = toset([for a in values(var.google.admin_assignments) : a.role_name])
  name     = each.key
}

resource "googleworkspace_role_assignment" "admin" {
  for_each    = var.google.admin_assignments
  role_id     = data.googleworkspace_role.admin[each.value.role_name].id
  assigned_to = googleworkspace_user.this[each.value.email].id
  scope_type  = "CUSTOMER"
}
