variable "account_id" {
  description = "Cloudflare account ID (cloudflare.account_id)."
  type        = string
}

variable "sites" {
  description = "The apps.sites output of the config module: name -> project, owner, repo, what deploys it (main or release), branch, build settings, previews, host and access (null when the site is public)."
  type = map(object({
    project       = string
    owner         = string
    repo          = string
    deploys_from  = optional(string, "main")
    branch        = string
    build_command = string
    output_dir    = string
    root_dir      = string
    previews      = bool
    host          = optional(string)
    access = optional(object({
      protect = string
      app     = string
      policy  = string
      allow   = list(string)
      session = string
    }))
  }))
}

variable "zone_id" {
  description = "The zone that holds each site's host (cf-account's zone_id). May be null only when no site has a host."
  type        = string
  default     = null
}

variable "access_idp_id" {
  description = "cf-account's access_idp_id: the Google sign-in Access uses. Needed only when a site has access."
  type        = string
  default     = null
}

variable "access_group_ids" {
  description = "cf-account's access_group_ids: cf-shared-<role> or team-<team> -> Access group ID. Needed only when a site has access."
  type        = map(string)
  default     = {}
}

variable "functions" {
  description = "Site -> Pages Functions production settings: compatibility date and flags, D1 databases (binding -> database ID), KV namespaces (binding -> namespace ID), R2 buckets (binding -> bucket name) and plain variables. A site left out gets none."
  type = map(object({
    compatibility_date  = optional(string, "2025-09-01")
    compatibility_flags = optional(list(string), ["nodejs_compat"])
    d1                  = optional(map(string), {})
    kv                  = optional(map(string), {})
    r2                  = optional(map(string), {})
    vars                = optional(map(string), {})
  }))
  default = {}
}

variable "function_secrets" {
  description = "Site -> secret name -> value, set as the site's production secrets. Only for sites in functions."
  type        = map(map(string))
  default     = {}
  sensitive   = true
}

variable "bypass_paths" {
  description = "Site -> paths under its custom host and <project>.pages.dev that skip Access, such as [\"/api/public\"]. Callers there must prove themselves another way."
  type        = map(list(string))
  default     = {}
}
