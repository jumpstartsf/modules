variable "network" {
  description = "One entry of the config module's networks output."
  type        = any

  validation {
    condition     = contains(["vpc", "hub"], var.network.mode)
    error_message = "network.mode must be vpc or hub to have a network."
  }
  validation {
    condition = try(
      cidrsubnet(var.network.cidr, 0, 0) == var.network.cidr
      && tonumber(split("/", var.network.cidr)[1]) >= 16
      && tonumber(split("/", var.network.cidr)[1]) <= 22,
      false,
    )
    error_message = "An environment's cidr must be between a /16 and a /22, written from its first address, such as 10.20.0.0/16."
  }
  validation {
    condition     = try(var.network.azs >= 2 && var.network.azs <= 6, false)
    error_message = "An environment's azs must be 2 to 6. Load balancers and databases need two."
  }
}

variable "transit_gateway_id" {
  description = "The hub's Transit Gateway, shared with this account. Needed with network.mode: hub, and only then."
  type        = string
  default     = null

  validation {
    condition     = (var.network.mode == "hub") == (var.transit_gateway_id != null)
    error_message = "network.mode: hub needs transit_gateway_id, because private containers have no other way out. In vpc mode leave it out."
  }
}

variable "flow_logs_bucket" {
  description = "The network log bucket from aws-log-archive. Needed when features.logs.flow_logs is on."
  type        = string
  default     = null

  validation {
    condition     = var.network.flow_logs == null || var.flow_logs_bucket != null
    error_message = "features.logs.flow_logs is on, so pass flow_logs_bucket: aws-log-archive's network_bucket."
  }
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
