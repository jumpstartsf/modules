variable "account_id" {
  description = "Cloudflare account ID (cloudflare.account_id)."
  type        = string
}

variable "sites" {
  description = "The apps.sites output of the config module: name -> project, owner, repo, branch, build settings, previews and host."
  type = map(object({
    project       = string
    owner         = string
    repo          = string
    branch        = string
    build_command = string
    output_dir    = string
    root_dir      = string
    previews      = bool
    host          = optional(string)
  }))
}

variable "zone_id" {
  description = "The zone that holds each site's host (cf-account's zone_id). May be null only when no site has a host."
  type        = string
  default     = null
}
