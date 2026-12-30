variable "hub" {
  description = "The monitoring_hub output of the config module."
  type        = any
}

variable "account_names" {
  description = "Account ID to the name pages call it by, such as { \"123456789012\" = \"acme prod\" }. Other accounts go by their ID."
  type        = map(string)
  default     = {}
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
