variable "account_id" {
  description = "Cloudflare account ID (cloudflare.account_id)."
  type        = string
}

variable "zone_id" {
  description = "The zone that holds each app's host (cf-account's zone_id)."
  type        = string
}

variable "apps" {
  description = "The apps.cloudflare_apps output of the config module: <env>/<name> -> its Worker, host, D1 database, health check, and access (null when the app is public)."
  type = map(object({
    name          = string
    env           = string
    worker        = string
    host          = string
    health_check  = string
    database      = bool
    database_name = string
    location      = optional(string)
    jurisdiction  = optional(string)
    access = optional(object({
      app     = string
      policy  = string
      allow   = list(string)
      session = string
    }))
  }))
}

variable "access_idp_id" {
  description = "cf-account's access_idp_id: the Google sign-in Access uses. Needed only when an app has access."
  type        = string
  default     = null
}

variable "access_group_ids" {
  description = "cf-account's access_group_ids: cf-shared-<role> or team-<team> -> Access group ID. Needed only when an app has access."
  type        = map(string)
  default     = {}
}
