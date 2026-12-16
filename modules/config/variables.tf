variable "config_file" {
  description = "Path to the client's jumpstart.yaml."
  type        = string
}

variable "defaults_file" {
  description = "Path to the defaults file. Leave null to use the one shipped with this module."
  type        = string
  default     = null
}
