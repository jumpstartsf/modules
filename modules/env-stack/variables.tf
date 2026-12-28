variable "env" {
  description = "The environment, a key of environments in jumpstart.yaml."
  type        = string
}

variable "config" {
  description = "The whole config module: module.config."
  type        = any

  validation {
    condition     = contains(keys(var.config.environments), var.env)
    error_message = "environments in jumpstart.yaml has no ${var.env}. The stack's folder is named after its environment."
  }
  validation {
    condition = var.config.network.mode != "none" || length([
      for x in concat(values(var.config.apps.services), values(var.config.apps.databases), values(var.config.apps.caches)) : x if x.env == var.env
    ]) == 0
    error_message = "network.mode is none, and the services, databases and caches in ${var.env} need a network. Set network.mode: vpc in jumpstart.yaml."
  }
  validation {
    condition = var.config.network.mode != "hub" || try(var.config.network.transit_gateway_id, null) != null || length([
      for x in concat(values(var.config.apps.services), values(var.config.apps.databases), values(var.config.apps.caches)) : x if x.env == var.env
    ]) == 0
    error_message = "network.mode is hub, the default at the enterprise scale, and Jumpstart doesn't build the hub yet. In jumpstart.yaml, set network.mode: vpc, or network.transit_gateway_id to a Transit Gateway of yours."
  }
}

variable "account_ids" {
  description = "Account key to account ID, from aws-organization's account_ids."
  type        = map(string)
}

variable "plan_only" {
  description = "True when signed in with CI's plan role, which may not read secrets. The plan is the same, and an apply stops."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
