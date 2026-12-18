output "guardduty" {
  description = "GuardDuty, or null when off: the regions it runs in, the delegated administrator's detector per region, and which protection plans are on."
  value = local.gd == null ? null : {
    regions          = local.regions
    admin_account_id = data.aws_caller_identity.admin.account_id
    admin_detectors  = { for r, d in aws_guardduty_detector.admin : r => d.id }
    mgmt_detectors   = { for r, d in aws_guardduty_detector.mgmt : r => d.id }
    protections      = sort([for name, on in local.features : name if on])
  }
}
