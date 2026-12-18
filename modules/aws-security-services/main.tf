# Org-wide security services, run from security-audit as their delegated
# administrator so the management account holds no security tooling of its
# own. The default provider is security-audit; aws.mgmt is the management
# account. Every resource is regional and repeated in each allowed region
# through the AWS provider's per-resource region.
#
# GuardDuty, per region:
#   1. A detector in security-audit and one in the management account.
#   2. The management account names security-audit GuardDuty's delegated
#      administrator.
#   3. security-audit turns GuardDuty on for every account in the org,
#      existing and future (auto-enable ALL; up to 24 hours to reach them),
#      and adds the management account as a member, which auto-enable
#      leaves out.
#   4. Each protection plan is set explicitly, for the org and for both
#      accounts (the management account's through the administrator, once
#      it is a member): AWS turns most on by default and bills each one. Off
#      unless features.security.guardduty_protections names it.
#
# Turning GuardDuty off removes the delegation and both detectors; member
# accounts keep GuardDuty on until someone turns it off there.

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

  # Once it is a member, the delegated administrator sets its frequency.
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

  # Its own detector first, so AWS doesn't make one Terraform doesn't know.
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

# Auto-enable never covers the management account, and it must have its own
# detector before it can join.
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

# Once it's a member, only the delegated administrator may change the
# management account's protection plans.
resource "aws_guardduty_member_detector_feature" "mgmt" {
  for_each    = local.region_features
  region      = each.value.region
  detector_id = aws_guardduty_detector.admin[each.value.region].id
  account_id  = data.aws_caller_identity.mgmt.account_id
  name        = each.value.name
  status      = each.value.on ? "ENABLED" : "DISABLED"

  depends_on = [aws_guardduty_member.mgmt]
}
