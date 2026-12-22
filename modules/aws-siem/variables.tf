variable "siem" {
  description = "logs.siem from the config module: names, what the rules expect, and who may search."
  type        = any
}

variable "archive_bucket" {
  description = "The org's log archive (aws-log-archive): the SIEM reads CloudTrail there and keeps its own records under siem/."
  type        = object({ id = string, arn = string })
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
