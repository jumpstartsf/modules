variable "aws" {
  description = "The aws output of the config module."
  type        = any
}

variable "account_ids" {
  description = "Account key to account ID, from the aws-organization module."
  type        = map(string)
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
