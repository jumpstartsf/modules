variable "vault" {
  description = <<-EOT
    The vault this module creates in the provider's account and region.
    kind: standard (own KMS key, optional lock) or air-gapped (AWS Backup's
    logically air-gapped vault: always compliance-locked, AWS-owned key).
    lock (standard only): null, GOVERNANCE or COMPLIANCE.
    min_days and max_days bound how long a recovery point may be kept; an
    air-gapped vault needs both.
  EOT
  type = object({
    name      = string
    kind      = optional(string, "standard")
    key_alias = optional(string)
    lock      = optional(string)
    min_days  = optional(number, 1)
    max_days  = optional(number)
  })

  validation {
    condition     = contains(["standard", "air-gapped"], var.vault.kind)
    error_message = "vault.kind must be standard or air-gapped."
  }
  validation {
    condition     = var.vault.lock == null || contains(["GOVERNANCE", "COMPLIANCE"], coalesce(var.vault.lock, "-"))
    error_message = "vault.lock must be null, GOVERNANCE or COMPLIANCE."
  }
  validation {
    condition     = var.vault.kind == "standard" || var.vault.max_days != null
    error_message = "An air-gapped vault needs max_days."
  }
}

variable "accept_org_copies" {
  description = "Let other accounts in the organization copy backups into this vault (the backup account's air-gapped vault)."
  type        = bool
  default     = false
}

variable "org_id" {
  description = "The organization's ID (o-...), when accept_org_copies."
  type        = string
  default     = null
}

variable "plan" {
  description = "One entry of the config module's backup.envs output, or null for a vault that only receives copies."
  type        = any
  default     = null
}

variable "copy_to" {
  description = "Vault ARNs every recovery point is copied to: the backup account's air-gapped vault and/or the second region's vault."
  type        = list(string)
  default     = []
}

variable "restore_tests" {
  description = "When plan.restore_testing: one entry per database to test (aws-postgres restore_test outputs), keyed by a name of letters, digits and underscores."
  type = map(object({
    resource_type = string
    resource_arn  = string
    metadata      = map(string)
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.restore_tests) : can(regex("^[A-Za-z0-9_]+$", k))])
    error_message = "Restore test names may hold only letters, digits and underscores."
  }
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
