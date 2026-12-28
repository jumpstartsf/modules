variable "cache" {
  description = "One entry of the config module's apps.caches output."
  type        = any
}

variable "network" {
  description = "vpc_id and the private (data tier) subnets the cache lives in, in at least two AZs."
  type = object({
    vpc_id     = string
    subnet_ids = list(string)
  })
}

variable "alerts_topic_arn" {
  description = "From aws-ecs-platform: where the memory alarm goes. Required when cache.alarms."
  type        = string
  default     = null
}

variable "password_version" {
  description = "Add one to replace the password. The old one keeps working until the services have restarted; add one again to end it."
  type        = number
  default     = 1
}

variable "plan_only" {
  description = "For a sign-in that may not read secrets, such as CI's plan role: the plan then leaves the password alone. An apply with it stops before it changes anything."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
