# Test harness: wires the modules the way the starter stacks do, against the
# Acme example, so `terraform test` can check them with a mocked AWS provider.
# Run from this folder:  terraform init && terraform test

terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    # Named here so the tests can mock it; aws-organization waits with it.
    time = {
      source  = "hashicorp/time"
      version = "~> 0.12"
    }
  }
}

variable "config_file" {
  type    = string
  default = "../../examples/acme/jumpstart.yaml"
}

module "config" {
  source      = "../../modules/config"
  config_file = var.config_file
}

provider "aws" {
  region = module.config.aws.primary_region
}

# In a client repo these are the management account and the backup copy
# region; here every provider is the same mocked account.
provider "aws" {
  alias  = "mgmt"
  region = module.config.aws.primary_region
}

provider "aws" {
  alias  = "dr"
  region = coalesce(try(module.config.scale.features.backup.copy_region, null), module.config.aws.primary_region)
}

module "bootstrap" {
  source = "../../modules/aws-bootstrap"
  aws    = module.config.aws
  ci     = module.config.ci
  tags   = module.config.tags
}

module "organization" {
  source = "../../modules/aws-organization"
  aws    = module.config.aws
  ci     = module.config.ci
  tags   = module.config.tags
}

module "sso" {
  source      = "../../modules/aws-sso"
  aws         = module.config.aws
  account_ids = module.organization.account_ids
  tags        = module.config.tags
}

# ---- Golden paths: every env in one mocked account. In a client repo each env
# is its own stack, in its own account.

module "network" {
  for_each           = module.config.networks
  source             = "../../modules/env-vpc"
  network            = each.value
  transit_gateway_id = each.value.mode == "hub" ? "tgw-0123456789abcdef0" : null
  flow_logs_bucket   = each.value.flow_logs == null ? null : module.log_archive.network_bucket
  tags               = module.config.tags
}

# ---- Log archive (security-audit) and the org trail (management) -----------

module "log_archive" {
  source = "../../modules/aws-log-archive"
  providers = {
    aws      = aws
    aws.mgmt = aws.mgmt
  }
  logs                 = module.config.logs
  aws                  = module.config.aws
  org_id               = module.organization.organization_id
  workload_account_ids = sort([for k, a in module.config.aws.accounts : module.organization.account_ids[k] if endswith(k, "-workloads")])
  tags                 = module.config.tags
}

# ---- Security services (security-audit, delegated by the management account) --

module "security_services" {
  source = "../../modules/aws-security-services"
  providers = {
    aws      = aws
    aws.mgmt = aws.mgmt
  }
  security         = module.config.security
  management_email = module.config.aws.accounts["mgmt"].email
  tags             = module.config.tags
}

output "guardduty" {
  value = module.security_services.guardduty
}

module "ecs_platform" {
  for_each = module.config.apps.platforms
  source   = "../../modules/aws-ecs-platform"
  platform = each.value
  network = {
    vpc_id            = module.network[each.key].vpc_id
    vpc_cidr          = module.network[each.key].vpc_cidr
    public_subnet_ids = module.network[each.key].public_subnet_ids
  }
  certificate_arn    = "arn:aws:acm:us-west-2:111111111111:certificate/00000000-0000-0000-0000-000000000000"
  access_logs_bucket = each.value.access_logs == null ? null : module.log_archive.network_bucket
  tags               = module.config.tags
}

module "postgres" {
  for_each = module.config.apps.databases
  source   = "../../modules/aws-postgres"
  database = each.value
  network  = { vpc_id = module.network[each.value.env].vpc_id, subnet_ids = module.network[each.value.env].data_subnet_ids }
  # The backup account copies protected snapshots, so it may use their key.
  key_user_account_ids = module.config.backup.central_vault == null ? [] : [module.organization.account_ids[module.config.backup.central_vault.account]]
  tags                 = module.config.tags
}

module "redis" {
  for_each         = module.config.apps.caches
  source           = "../../modules/aws-redis"
  cache            = each.value
  network          = { vpc_id = module.network[each.value.env].vpc_id, subnet_ids = module.network[each.value.env].data_subnet_ids }
  alerts_topic_arn = module.ecs_platform[each.value.env].alerts_topic_arn
  tags             = module.config.tags
}

# ---- Backups -------------------------------------------------------------------

module "backup_central" {
  count  = module.config.backup.central_vault == null ? 0 : 1
  source = "../../modules/aws-backup"
  vault = {
    name     = module.config.backup.central_vault.name
    kind     = "air-gapped"
    min_days = module.config.backup.central_vault.min_days
    max_days = module.config.backup.central_vault.max_days
  }
  accept_org_copies = true
  org_id            = module.organization.organization_id
  tags              = module.config.tags
}

module "backup_dr" {
  for_each  = { for e, b in module.config.backup.envs : e => b if b.copy_region != null }
  source    = "../../modules/aws-backup"
  providers = { aws = aws.dr }
  vault = {
    name     = each.value.region_vault
    lock     = each.value.vault_lock
    max_days = max(each.value.daily_days, each.value.monthly_days)
  }
  tags = module.config.tags
}

module "backup" {
  for_each = module.config.backup.envs
  source   = "../../modules/aws-backup"
  vault = {
    name      = each.value.vault
    key_alias = each.value.vault_key_alias
    lock      = each.value.vault_lock
    max_days  = max(each.value.daily_days, each.value.monthly_days)
  }
  plan = each.value
  copy_to = concat(
    [for m in module.backup_central : m.vault_arn if each.value.copy_to_central],
    [for e, m in module.backup_dr : m.vault_arn if e == each.key],
  )
  restore_tests = {
    for k, d in module.postgres : replace(module.config.apps.databases[k].name, "-", "_") => d.restore_test
    if module.config.apps.databases[k].env == each.key
  }
  tags = module.config.tags
}

module "ecs_service" {
  for_each = module.config.apps.services
  source   = "../../modules/aws-ecs-service"
  service  = each.value
  platform = {
    cluster_arn           = module.ecs_platform[each.value.env].cluster_arn
    cluster_name          = module.ecs_platform[each.value.env].cluster_name
    https_listener_arn    = module.ecs_platform[each.value.env].https_listener_arn
    alb_security_group_id = module.ecs_platform[each.value.env].alb_security_group_id
    alb_arn_suffix        = module.ecs_platform[each.value.env].alb_arn_suffix
    public_tasks          = module.config.apps.platforms[each.value.env].public_tasks
    alerts_topic_arn      = module.ecs_platform[each.value.env].alerts_topic_arn
    deploy_infra_role_arn = module.ecs_platform[each.value.env].deploy_infra_role_arn
  }
  network = {
    vpc_id     = module.network[each.value.env].vpc_id
    subnet_ids = module.network[each.value.env].task_subnet_ids
  }
  listener_priority        = 100 + index(sort([for k, s in module.config.apps.services : k if s.env == each.value.env]), each.key)
  github_oidc_provider_arn = module.ecs_platform[each.value.env].github_oidc_provider_arn
  boundary_policy_arn      = "arn:aws:iam::111111111111:policy/${module.config.aws.boundary_policy}"
  database                 = each.value.database == null ? null : module.postgres[each.value.database].connection
  cache                    = each.value.cache == null ? null : module.redis[each.value.cache].connection
  # Releases: the source env's registry lets the release envs' deploy roles
  # read it; each release env's deploy role reads the source registry.
  release_pullers = [for p in each.value.release_pullers : {
    account_id  = module.organization.account_ids[p.account]
    deploy_role = p.deploy_role
  }]
  release_source_repository_arn = (each.value.release_source == null ? null
  : "arn:aws:ecr:${module.config.aws.primary_region}:${module.organization.account_ids[each.value.release_source.account]}:repository/${each.value.release_source.ecr_repository}")
  tags = module.config.tags
}

output "networks" {
  value = { for k, m in module.network : k => {
    cidr         = m.vpc_cidr
    data_subnets = length(m.data_subnet_ids)
    public_tasks = m.task_subnet_ids == m.public_subnet_ids
  } }
}

output "services" {
  value = { for k, m in module.ecs_service : k => m.service_name }
}

output "release_pull" {
  value = { for k, m in module.ecs_service : k => length(m.release_pull_principals) if length(m.release_pull_principals) > 0 }
}

output "databases" {
  value = { for k, m in module.postgres : k => m.identifier }
}

output "caches" {
  value = { for k, m in module.redis : k => m.identifier }
}

output "backup_vaults" {
  value = merge(
    { for k, m in module.backup : k => m.vault_name },
    { for m in module.backup_central : "central" => m.vault_name },
    { for k, m in module.backup_dr : "${k}-dr" => m.vault_name },
  )
}

output "trail" {
  value = module.log_archive.trail_arn
}

output "mgmt_trail" {
  value = module.log_archive.mgmt_trail_arn
}

output "root_signin" {
  value = module.organization.root_signin
}

output "log_buckets" {
  value = [module.log_archive.archive_bucket, module.log_archive.network_bucket]
}

output "evidence" {
  value = {
    bucket   = module.log_archive.evidence_bucket
    role_arn = module.log_archive.evidence_role_arn
    reader   = module.log_archive.evidence_reader_role_arn
  }
}

output "siem" {
  value = module.log_archive.siem
}

output "state_bucket" {
  value = module.bootstrap.state_bucket
}

output "plan_workflows" {
  value = module.bootstrap.plan_workflows
}

output "apply_workflows" {
  value = module.bootstrap.apply_workflows
}

output "trusted_subjects" {
  value = module.bootstrap.trusted_subjects
}

output "scp_bytes" {
  value = module.organization.scp_bytes
}

output "account_ids" {
  value = module.organization.account_ids
}

output "sandbox" {
  value = module.organization.sandbox
}

output "sandbox_cleanup" {
  value = module.organization.sandbox_cleanup
}

output "sandbox_assignments" {
  value = module.sso.sandbox_assignments
}

output "ci_apply_subjects" {
  value = module.organization.ci_apply_subjects
}

output "ci_stacksets" {
  value = module.organization.ci_stacksets
}

output "ci_role_arns" {
  value = module.organization.ci_role_arns
}

output "permission_set_arns" {
  value = module.sso.permission_set_arns
}

output "group_ids" {
  value = module.sso.group_ids
}

# ---- Monitoring hub (Jumpstart's own org only) ---------------------------------

module "monitoring_hub" {
  count  = module.config.monitoring_hub == null ? 0 : 1
  source = "../../modules/aws-monitoring-hub"
  hub    = module.config.monitoring_hub
  tags   = module.config.tags
}

output "monitoring" {
  value = module.organization.monitoring
}

output "monitoring_hub" {
  value = one(module.monitoring_hub[*].clients)
}

output "monitoring_console" {
  value = one(module.monitoring_hub[*].console)
}

output "monitoring_sinks" {
  value = one(module.monitoring_hub[*].sink_arns)
}

output "monitoring_template" {
  value = module.organization.monitoring_template
}

# ---- CI runners (hybrid package only) ------------------------------------------

module "ci_runners" {
  count   = module.config.runners.codebuild == null ? 0 : 1
  source  = "../../modules/aws-ci-runners"
  runners = module.config.runners.codebuild
  tags    = module.config.tags
}

output "ci_runner_projects" {
  value = one(module.ci_runners[*].labels)
}
