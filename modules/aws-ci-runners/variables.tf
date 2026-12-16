variable "runners" {
  description = "module.config.runners.codebuild: the connection, role, projects and repos, already named."
  type = object({
    account            = string
    connection         = string
    role               = string
    connected          = bool
    github_org         = string
    repositories       = list(string)
    log_retention_days = number
    projects = map(object({
      name             = string
      log_group        = string
      compute_type     = string
      environment_type = string
      image            = string
    }))
  })
}

variable "tags" {
  type    = map(string)
  default = {}
}
