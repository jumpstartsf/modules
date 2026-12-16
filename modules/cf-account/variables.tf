variable "cloudflare" {
  description = "The cloudflare output of the config module."
  type        = any
}

variable "domain" {
  description = "The client's domain (client.domain): the zone."
  type        = string
}

variable "google_idp_client_secret" {
  description = "Secret of the Google OAuth client Zero Trust signs people in with (TF_VAR_google_idp_client_secret). Needed by the apply that creates the sign-in; plans can leave it null."
  type        = string
  default     = null
  sensitive   = true
}
