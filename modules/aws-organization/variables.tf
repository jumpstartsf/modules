variable "aws" {
  description = "The aws output of the config module."
  type        = any
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}

variable "ci" {
  description = "The ci output of the config module. Null skips the member-account CI roles."
  type        = any
  default     = null
}
