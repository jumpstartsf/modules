# Threat detection for the whole organization: GuardDuty in every account and
# allowed region, run from the security-audit account.
#
# GuardDuty's extra protection plans are billed one by one, so each stays off
# unless features.security.guardduty_protections names it. New accounts are
# covered automatically, within 24 hours.
#
# The default provider is security-audit; aws.mgmt is the management account.
# Turning GuardDuty off here leaves it on in member accounts until someone
# turns it off there.

locals {
  gd       = var.security.guardduty
  regions  = local.gd == null ? [] : local.gd.regions
  features = local.gd == null ? {} : local.gd.features
  # "<region>/<FEATURE>" -> { region, name, on }
  region_features = merge(concat([{}], [for r in local.regions : {
    for name, on in local.features : "${r}/${name}" => { region = r, name = name, on = on }
  }])...)
}

data "aws_caller_identity" "mgmt" {
  provider = aws.mgmt
}

data "aws_caller_identity" "admin" {}

# ---- 1. Detectors --------------------------------------------------------------

resource "aws_guardduty_detector" "admin" {
  for_each                     = toset(local.regions)
  region                       = each.key
  enable                       = true
  finding_publishing_frequency = local.gd.finding_frequency
  tags                         = var.tags
}

resource "aws_guardduty_detector" "mgmt" {
  provider                     = aws.mgmt
  for_each                     = toset(local.regions)
  region                       = each.key
  enable                       = true
  finding_publishing_frequency = local.gd.finding_frequency
  tags                         = var.tags

  # The delegated administrator sets this once the account is a member.
  lifecycle {
    ignore_changes = [finding_publishing_frequency]
  }
}

resource "aws_guardduty_detector_feature" "admin" {
  for_each    = local.region_features
  region      = each.value.region
  detector_id = aws_guardduty_detector.admin[each.value.region].id
  name        = each.value.name
  status      = each.value.on ? "ENABLED" : "DISABLED"
}

# ---- 2. Delegated administrator -----------------------------------------------

resource "aws_guardduty_organization_admin_account" "this" {
  provider         = aws.mgmt
  for_each         = toset(local.regions)
  region           = each.key
  admin_account_id = data.aws_caller_identity.admin.account_id

  # The account's own detector must exist first.
  depends_on = [aws_guardduty_detector.admin]
}

# ---- 3. Every account in the org -----------------------------------------------

resource "aws_guardduty_organization_configuration" "this" {
  for_each                         = toset(local.regions)
  region                           = each.key
  detector_id                      = aws_guardduty_detector.admin[each.key].id
  auto_enable_organization_members = "ALL"

  depends_on = [aws_guardduty_organization_admin_account.this]
}

resource "aws_guardduty_organization_configuration_feature" "this" {
  for_each    = local.region_features
  region      = each.value.region
  detector_id = aws_guardduty_detector.admin[each.value.region].id
  name        = each.value.name
  auto_enable = each.value.on ? "ALL" : "NONE"

  depends_on = [aws_guardduty_organization_configuration.this]
}

# The management account isn't covered automatically.
resource "aws_guardduty_member" "mgmt" {
  for_each    = toset(local.regions)
  region      = each.key
  detector_id = aws_guardduty_detector.admin[each.key].id
  account_id  = data.aws_caller_identity.mgmt.account_id
  email       = var.management_email

  depends_on = [
    aws_guardduty_detector.mgmt,
    aws_guardduty_organization_configuration_feature.this,
  ]

  lifecycle {
    ignore_changes = [email]
  }
}

# Set by the delegated administrator, once the account is a member.
resource "aws_guardduty_member_detector_feature" "mgmt" {
  for_each    = local.region_features
  region      = each.value.region
  detector_id = aws_guardduty_detector.admin[each.value.region].id
  account_id  = data.aws_caller_identity.mgmt.account_id
  name        = each.value.name
  status      = each.value.on ? "ENABLED" : "DISABLED"

  depends_on = [aws_guardduty_member.mgmt]
}
