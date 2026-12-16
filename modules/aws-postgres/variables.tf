variable "database" {
  description = "One entry of the config module's apps.databases output."
  type        = any
}

variable "network" {
  description = "vpc_id and the private (data tier) subnets the database lives in, in at least two AZs."
  type = object({
    vpc_id     = string
    subnet_ids = list(string)
  })
}

variable "key_user_account_ids" {
  description = "Accounts that may use the database's KMS key, such as the backup account, so AWS Backup can copy its snapshots there."
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
