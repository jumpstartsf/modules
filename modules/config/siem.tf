# The SIEM (docs/siem.md) comes with Jumpstart's paid plans, whose modules have
# this file in full. Here its switch only says so.

locals {
  siem_on  = false
  siem     = null
  bad_siem = local.features.security.siem == false ? [] : ["features.security.siem comes with Jumpstart's paid plans and isn't in these modules; set it to false"]
}
