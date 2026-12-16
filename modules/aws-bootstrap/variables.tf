variable "aws" {
  description = "The aws output of the config module."
  type        = any
}

variable "ci" {
  description = "The ci output of the config module."
  type        = any

  validation {
    condition     = var.ci.repo != null
    error_message = "Set ci.repo in jumpstart.yaml: the repo in github.org that holds infra/."
  }
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
