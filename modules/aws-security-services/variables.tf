variable "security" {
  description = "The security output of the config module."
  type        = any
}

variable "management_email" {
  description = "The management account's root email (module.config.aws.accounts.mgmt.email). GuardDuty needs it to add the management account as a member."
  type        = string
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
