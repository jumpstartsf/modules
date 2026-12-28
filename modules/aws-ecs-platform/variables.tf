variable "platform" {
  description = "One entry of the config module's apps.platforms output."
  type        = any
}

variable "network" {
  description = "The environment's VPC: vpc_id, vpc_cidr and public_subnet_ids."
  type = object({
    vpc_id            = string
    vpc_cidr          = string
    public_subnet_ids = list(string)
  })
}

variable "certificate_arn" {
  description = "An issued ACM certificate for platform.certificate_domain. The environment's stack makes it, and the record in Cloudflare that proves the domain is yours."
  type        = string
}

variable "ingress_cidrs" {
  description = "Who may reach the load balancer. Pass Cloudflare's IP ranges so traffic must come through Cloudflare."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "behind_cloudflare" {
  description = "Whether visitors come through Cloudflare's proxy. The WAF then counts requests by the address in CF-Connecting-IP, and by the caller's own address otherwise."
  type        = bool
  default     = true
}

variable "create_github_oidc" {
  description = "Create GitHub's OIDC provider in this account. Leave false in Jumpstart accounts: the CI StackSet already put one there, and an account can have only one."
  type        = bool
  default     = false
}

variable "access_logs_bucket" {
  description = "The network log bucket from aws-log-archive, when features.logs.alb_access_logs is on. Must be in this region."
  type        = string
  default     = null
}

variable "waf_rate_limit" {
  description = "Requests per client per 5 minutes before WAF blocks it."
  type        = number
  default     = 2000
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}
