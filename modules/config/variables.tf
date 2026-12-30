variable "config_file" {
  description = "Path to the client's jumpstart.yaml."
  type        = string
}

variable "defaults_file" {
  description = "Path to the defaults file. Leave null to use the one shipped with this module."
  type        = string
  default     = null
}

variable "release_app_id" {
  description = "ID of the GitHub App that makes release tags, when github.release_app_id isn't set. The github stack passes the client's GitHub access app, whose ID is known only once the app exists."
  type        = number
  default     = null
}

variable "grade_only" {
  description = "Grade SOC 2 without failing on gaps, even when compliance.soc2 is enforced. For the nightly report, which reads the grades and applies nothing. Stacks leave it false."
  type        = bool
  default     = false
}
