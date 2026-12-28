variable "google" {
  description = "The google output of the config module."
  type        = any
}

variable "read_google" {
  description = "false plans without calling Google, for pull requests, which get no Google sign-in. Plan with -refresh=false too, and never apply it."
  type        = bool
  default     = true
}
