variable "github" {
  description = "The github output of the config module."
  type        = any
}

variable "account_ids" {
  description = "Account key -> AWS account ID (the aws-org stack's account_ids output). Fills in the account variables of each GitHub environment and repo; a variable whose account doesn't exist yet is left out."
  type        = map(string)
  default     = {}
}

variable "repo_variables" {
  description = "Repo -> name -> value: more repository variables, for values the stack reads from AWS, such as the sign-in address `dev login` uses."
  type        = map(map(string))
  default     = {}
}
