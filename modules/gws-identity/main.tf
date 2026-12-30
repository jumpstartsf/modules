# People and groups in Google Workspace or Cloud Identity Free: every account,
# the team groups, the access groups that AWS, GitHub and Cloudflare read, and
# Google admin roles.
#
# Never deletes a person. To offboard someone, set status: suspended.

# ---- Custom schema ---------------------------------------------------------
# Each person's GitHub username.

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
# An admin sets the first password in the admin console. The person changes it
# at first sign-in.

# People who had an account before Jumpstart, for the stack to import.
data "googleworkspace_users" "existing" {
  count = try(var.google.existing, false) && var.read_google ? 1 : 0
}

locals {
  existing_users = { for u in flatten(data.googleworkspace_users.existing[*].users) : lower(u.primary_email) => u if contains(keys(var.google.users), lower(u.primary_email)) }
  # What other tools keep in a person's profile, next to Jumpstart's own field.
  other_schemas = { for email, u in local.existing_users : email => [
    for s in u.custom_schemas : { schema_name = s.schema_name, schema_values = s.schema_values } if s.schema_name != var.google.schema_name
  ] }
}

# What a plan without Google needs to know. The first apply writes it down.
resource "terraform_data" "profile" {
  for_each = try(var.google.existing, false) ? var.google.users : {}
  input    = lookup(local.other_schemas, each.key, [])

  lifecycle {
    ignore_changes = [input]
  }
}

resource "terraform_data" "admin_role" {
  for_each = local.admin_roles
  input    = var.read_google ? data.googleworkspace_role.admin[each.key].id : null

  lifecycle {
    ignore_changes = [input]
  }
}

# Until then nobody can sign in: what Google gets is a random hash, and nobody
# knows a password that has it. So the state holds no password either.
resource "random_id" "no_password" {
  for_each    = var.google.users
  byte_length = 20 # as long as a SHA-1 hash
}

# Older accounts had a random first password in the state. It leaves the state,
# and nothing is deleted.
removed {
  from = random_password.initial
  lifecycle {
    destroy = false
  }
}

resource "googleworkspace_user" "this" {
  for_each = var.google.users

  primary_email                 = each.key
  password                      = random_id.no_password[each.key].hex
  hash_function                 = "SHA-1"
  change_password_at_next_login = true
  suspended                     = each.value.suspended

  name {
    given_name  = each.value.given_name
    family_name = each.value.family_name
  }

  dynamic "custom_schemas" {
    for_each = var.read_google ? lookup(local.other_schemas, each.key, []) : try(terraform_data.profile[each.key].output, [])
    content {
      schema_name   = custom_schemas.value.schema_name
      schema_values = custom_schemas.value.schema_values
    }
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
    # Deleting a user deletes their mail and files.
    prevent_destroy = true
    # People manage their own password and recovery details. The rest of a
    # profile is whatever Google or another tool holds.
    ignore_changes = [
      password, hash_function, change_password_at_next_login, recovery_email, recovery_phone,
      addresses, aliases, archived, external_ids, ims, include_in_global_address_list, ip_allowlist, keywords,
      languages, locations, org_unit_path, organizations, phones, posix_accounts, relations, ssh_public_keys, websites,
    ]
  }
}

# ---- Groups ----------------------------------------------------------------

resource "googleworkspace_group" "this" {
  for_each    = var.google.groups
  email       = each.value.email
  name        = each.key
  description = each.value.description
}

# Only this config changes who is in a group.
resource "googleworkspace_group_settings" "this" {
  for_each               = var.google.groups
  email                  = googleworkspace_group.this[each.key].email
  who_can_join           = "INVITED_CAN_JOIN"
  allow_external_members = false
  who_can_leave_group    = "NONE_CAN_LEAVE"
  # Only a group that receives alerts takes mail from outside the domain.
  who_can_post_message = try(each.value.external_mail, false) ? "ANYONE_CAN_POST" : null

  lifecycle {
    # Google sets these itself.
    ignore_changes = [primary_language, who_can_assist_content]
  }
}

# Members added by hand are removed on the next apply, also from a group that
# should have none, such as admin in production. In an existing setup, a group
# with nobody in jumpstart.yaml is left alone.
resource "googleworkspace_group_members" "this" {
  for_each = { for k, g in var.google.groups : k => g if length(g.members) > 0 || !try(var.google.existing, false) }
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
# Google's own admin roles, given to one person at a time. Roles assigned by
# hand are left alone.

locals {
  admin_roles = toset([for a in values(var.google.admin_assignments) : a.role_name])
}

data "googleworkspace_role" "admin" {
  for_each = var.read_google ? local.admin_roles : []
  name     = each.key
}

resource "googleworkspace_role_assignment" "admin" {
  for_each    = var.google.admin_assignments
  role_id     = var.read_google ? data.googleworkspace_role.admin[each.value.role_name].id : coalesce(terraform_data.admin_role[each.value.role_name].output, "looked up by the apply")
  assigned_to = googleworkspace_user.this[each.value.email].id
  scope_type  = "CUSTOMER"
}
