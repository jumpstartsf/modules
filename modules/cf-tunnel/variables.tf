variable "account_id" {
  description = "Cloudflare account ID (cloudflare.account_id)."
  type        = string
}

variable "zone_id" {
  description = "The zone that holds every tunnel service's host (cf-account's zone_id)."
  type        = string
}

variable "team" {
  description = "The Zero Trust team name (cloudflare.team). Needed when any service is internal."
  type        = string
  default     = null
}

variable "idp_id" {
  description = "The Google identity provider Access signs in with (cf-account's access_idp_id). Needed when any service is internal."
  type        = string
  default     = null
}

variable "group_ids" {
  description = "Access group name -> ID (cf-account's access_group_ids): the cf-shared-<role> and team-<team> groups."
  type        = map(string)
  default     = {}
}

variable "tunnels" {
  description = "The apps.tunnels output of the config module: name -> { name, replicas, connected }."
  type = map(object({
    name      = string
    replicas  = number
    connected = bool
  }))
}

variable "services" {
  description = "The apps.tunnel_services output of the config module: name -> the app's tunnel, origin, host, exposure and Access settings."
  type = map(object({
    tunnel             = string
    origin             = string
    host               = string
    internal           = bool
    enabled            = bool
    session            = string
    access_groups      = list(string)
    origin_server_name = optional(string)
    ca_pool            = optional(string)
    app_name           = string
    policy_name        = string
  }))
}

variable "alert_emails" {
  description = "Who a connected tunnel's health alert emails (apps.tunnel_alert_emails)."
  type        = list(string)
  default     = []
}
