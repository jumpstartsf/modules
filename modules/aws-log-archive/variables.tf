variable "logs" {
  description = "The logs output of the config module."
  type        = any
}

variable "aws" {
  description = "The aws output of the config module (log bucket names)."
  type        = any
}

variable "org_id" {
  description = "The organization's ID (o-...), from aws-organization."
  type        = string
}

variable "workload_account_ids" {
  description = "Accounts whose load balancers write access logs here. ELB needs each account ID spelled out in the bucket policy."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
