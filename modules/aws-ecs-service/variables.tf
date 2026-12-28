variable "service" {
  description = "One entry of the config module's apps.services output."
  type        = any
}

variable "platform" {
  description = "From the aws-ecs-platform module and the config's platform entry."
  type = object({
    cluster_arn           = string
    cluster_name          = string
    https_listener_arn    = string
    alb_security_group_id = string
    alb_arn_suffix        = string
    public_tasks          = bool
    alerts_topic_arn      = optional(string) # required when service.alarms
    deploy_infra_role_arn = optional(string) # required for blue-green and canary
  })
}

variable "network" {
  description = "vpc_id, and the subnets tasks run in: public ones when platform.public_tasks, private ones otherwise."
  type = object({
    vpc_id     = string
    subnet_ids = list(string)
  })
}

variable "listener_priority" {
  description = "Unique per load balancer. Blue-green and canary use the number 1000 higher. The environment's stack gives each service a fixed one."
  type        = number
}

variable "github_oidc_provider_arn" {
  description = "GitHub's OIDC provider in this account, from aws-ecs-platform."
  type        = string
}

variable "boundary_policy_arn" {
  description = "aws-org-workload-boundary-policy in this account; the task role carries it."
  type        = string
}

variable "database" {
  description = "From aws-postgres when the service uses a database: host, port, name, secret_arn and security_group_id. Null otherwise."
  type = object({
    host              = string
    port              = number
    name              = string
    secret_arn        = string
    security_group_id = string
  })
  default = null
}

variable "cache" {
  description = "From aws-redis when the service uses a cache: port, secret_arn (holds the whole REDIS_URL) and security_group_id. Null otherwise."
  type = object({
    port              = number
    secret_arn        = string
    security_group_id = string
  })
  default = null
}

variable "tags" {
  description = "Default tags, from module.config.tags."
  type        = map(string)
  default     = {}
}

variable "release_source_repository_arn" {
  description = "In an environment that deploys from release tags: the ECR repository of the environment its images come from (service.release_source), which the deploy role may read. Null elsewhere."
  type        = string
  default     = null
}

variable "release_pullers" {
  description = "In the environment release images come from: the deploy roles that may read this registry (service.release_pullers), with their account IDs filled in."
  type = list(object({
    account_id  = string
    deploy_role = string
  }))
  default = []
}
