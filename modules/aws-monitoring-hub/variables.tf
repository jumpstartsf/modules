variable "hub" {
  description = "The monitoring_hub output of the config module."
  type        = any
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
