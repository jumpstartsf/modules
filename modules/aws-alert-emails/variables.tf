variable "emails" {
  description = "Names from the config module: workflow (the state machine), workflow_role (what it runs as) and start_role (what EventBridge starts it with)."
  type        = object({ workflow = string, workflow_role = string, start_role = string })
}

variable "topic_arn" {
  description = "The SNS topic the emails go out through."
  type        = string
}

variable "kms_key_arn" {
  description = "The key that encrypts the topic, or null when it has none."
  type        = string
  default     = null
}

variable "account_names" {
  description = "Account ID to the name an email calls it by. An account that isn't here goes by its ID."
  type        = map(string)
  default     = {}
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
