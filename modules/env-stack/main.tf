# Everything one environment runs in AWS, joined together: its network, load
# balancer, certificate, services, databases, caches and backups, and each
# service's address in Cloudflare. It all comes from services, databases and
# caches in jumpstart.yaml, and with none of them listed it builds no network.
#
#   aws         the environment's account
#   aws.dr      the same account in the region backups are copied to
#   cloudflare  a token that can read the zone and edit its DNS

locals {
  c      = var.config
  region = local.c.aws.primary_region
  domain = local.c.client.domain

  services  = { for k, s in local.c.apps.services : s.name => s if s.env == var.env }
  databases = { for k, d in local.c.apps.databases : d.name => d if d.env == var.env }
  caches    = { for k, r in local.c.apps.caches : r.name => r if r.env == var.env }

  has_services = length(local.services) > 0
  has_network  = local.has_services || length(local.databases) > 0 || length(local.caches) > 0

  platform = try(local.c.apps.platforms[var.env], null)
  backup   = try(local.c.backup.envs[var.env], null)
  central  = local.c.backup.central_vault

  # aws-log-archive's bucket for flow logs and load balancer logs. Named here,
  # so that an environment doesn't wait for the logs stack's state.
  network_logs = format(local.c.aws.log_bucket_format, "network", var.account_ids[local.c.logs.account])

  # Cloudflare's free certificate covers api.acme.com but not api.dev.acme.com,
  # so only environments one level deep go through its proxy. The others answer
  # from their load balancer, with the certificate it has from AWS.
  proxied = try(local.platform.certificate_domain == "*.${local.domain}", false)

  # A fixed number for each service, from its name: numbering them in order
  # would renumber the others when one is added, and AWS refuses that. Blue-green
  # deploys use the number 1000 higher, so every other thousand stays free.
  slot       = { for n in keys(local.services) : n => parseint(substr(sha256(n), 0, 8), 16) % 24000 }
  priorities = { for n, s in local.slot : n => 1 + s + 1000 * floor(s / 1000) }
}

# ---- Network -----------------------------------------------------------------

module "network" {
  count              = local.has_network ? 1 : 0
  source             = "../env-vpc"
  network            = try(local.c.networks[var.env], { mode = local.c.network.mode })
  transit_gateway_id = local.c.network.transit_gateway_id
  flow_logs_bucket   = try(local.c.networks[var.env].flow_logs, null) == null ? null : local.network_logs
  tags               = var.tags
}

# ---- Certificate ---------------------------------------------------------------
# One for every service in the environment. AWS renews it as long as the DNS
# record that proves the domain is yours stays.

data "cloudflare_zone" "this" {
  count = local.has_services ? 1 : 0
  filter = {
    account = try({ id = local.c.cloudflare.account_id }, null)
    name    = local.domain
  }
}

resource "aws_acm_certificate" "this" {
  count             = local.has_services ? 1 : 0
  domain_name       = local.platform.certificate_domain
  validation_method = "DNS"
  tags              = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "cloudflare_dns_record" "certificate" {
  count   = local.has_services ? 1 : 0
  zone_id = data.cloudflare_zone.this[0].id
  name    = trimsuffix(one(aws_acm_certificate.this[0].domain_validation_options).resource_record_name, ".")
  type    = "CNAME"
  content = trimsuffix(one(aws_acm_certificate.this[0].domain_validation_options).resource_record_value, ".")
  proxied = false
  ttl     = 1
  comment = "Lets AWS renew the certificate for ${local.platform.certificate_domain}"
}

# The load balancer can use the certificate once AWS has seen the record.
resource "aws_acm_certificate_validation" "this" {
  count                   = local.has_services ? 1 : 0
  certificate_arn         = aws_acm_certificate.this[0].arn
  validation_record_fqdns = [cloudflare_dns_record.certificate[0].name]
}

# ---- Load balancer and cluster -------------------------------------------------

data "cloudflare_ip_ranges" "this" {
  count = local.proxied ? 1 : 0
}

locals {
  # Behind the proxy, only Cloudflare gets in.
  ingress_cidrs = local.proxied ? sort(data.cloudflare_ip_ranges.this[0].ipv4_cidrs) : ["0.0.0.0/0"]
}

module "platform" {
  count    = local.has_services ? 1 : 0
  source   = "../aws-ecs-platform"
  platform = local.platform
  network = {
    vpc_id            = module.network[0].vpc_id
    vpc_cidr          = module.network[0].vpc_cidr
    public_subnet_ids = module.network[0].public_subnet_ids
  }
  certificate_arn    = aws_acm_certificate_validation.this[0].certificate_arn
  behind_cloudflare  = local.proxied
  ingress_cidrs      = local.ingress_cidrs
  access_logs_bucket = local.platform.access_logs == null ? null : local.network_logs
  tags               = var.tags
}

# ---- Databases and caches ------------------------------------------------------

module "postgres" {
  for_each = local.databases
  source   = "../aws-postgres"
  database = each.value
  network  = { vpc_id = module.network[0].vpc_id, subnet_ids = module.network[0].data_subnet_ids }
  # The backup account copies protected snapshots, so it may use their key.
  key_user_account_ids = local.central == null ? [] : [var.account_ids[local.central.account]]
  tags                 = var.tags
}

module "redis" {
  for_each = local.caches
  source   = "../aws-redis"
  # Its alarm goes to the services' topic, so it has none until there is one.
  cache            = merge(each.value, { alarms = each.value.alarms && local.has_services })
  network          = { vpc_id = module.network[0].vpc_id, subnet_ids = module.network[0].data_subnet_ids }
  alerts_topic_arn = one(module.platform[*].alerts_topic_arn)
  plan_only        = var.plan_only
  tags             = var.tags
}

# ---- Services --------------------------------------------------------------------

module "service" {
  for_each = local.services
  source   = "../aws-ecs-service"
  service  = each.value
  platform = {
    cluster_arn           = module.platform[0].cluster_arn
    cluster_name          = module.platform[0].cluster_name
    https_listener_arn    = module.platform[0].https_listener_arn
    alb_security_group_id = module.platform[0].alb_security_group_id
    alb_arn_suffix        = module.platform[0].alb_arn_suffix
    public_tasks          = local.platform.public_tasks
    alerts_topic_arn      = module.platform[0].alerts_topic_arn
    deploy_infra_role_arn = module.platform[0].deploy_infra_role_arn
  }
  network = {
    vpc_id     = module.network[0].vpc_id
    subnet_ids = module.network[0].task_subnet_ids
  }
  listener_priority        = local.priorities[each.key]
  github_oidc_provider_arn = module.platform[0].github_oidc_provider_arn
  boundary_policy_arn      = "arn:aws:iam::${var.account_ids["${var.env}-workloads"]}:policy/${local.c.aws.boundary_policy}"
  database                 = each.value.database == null ? null : module.postgres[trimprefix(each.value.database, "${var.env}/")].connection
  cache                    = each.value.cache == null ? null : module.redis[trimprefix(each.value.cache, "${var.env}/")].connection
  # Releases copy the image their source environment ran: its registry lets the
  # release environments' deploy roles read it.
  release_pullers = [for p in each.value.release_pullers : {
    account_id  = var.account_ids[p.account]
    deploy_role = p.deploy_role
  }]
  release_source_repository_arn = (each.value.release_source == null ? null
  : "arn:aws:ecr:${local.region}:${var.account_ids[each.value.release_source.account]}:repository/${each.value.release_source.ecr_repository}")
  tags = var.tags
}

resource "cloudflare_dns_record" "service" {
  for_each = local.services
  zone_id  = data.cloudflare_zone.this[0].id
  name     = each.value.host
  type     = "CNAME"
  content  = module.platform[0].alb_dns_name
  proxied  = local.proxied
  ttl      = 1
  comment  = "Jumpstart service ${var.env}/${each.key}"

  lifecycle {
    precondition {
      condition     = length(distinct(values(local.priorities))) == length(local.priorities)
      error_message = "Two services in ${var.env} got the same number on the load balancer. Rename one of them."
    }
  }
}

# ---- Backups ---------------------------------------------------------------------
# When the scale has them: of everything in the account tagged backup=jumpstart.

locals {
  copy_to = concat(
    # Built by foundation/backup.
    try(local.backup.copy_to_central, false) ? ["arn:aws:backup:${local.region}:${var.account_ids[local.central.account]}:backup-vault:${local.central.name}"] : [],
    module.backup_dr[*].vault_arn,
  )
}

module "backup_dr" {
  count     = try(local.backup.copy_region, null) == null ? 0 : 1
  source    = "../aws-backup"
  providers = { aws = aws.dr }
  vault = {
    name     = local.backup.region_vault
    lock     = local.backup.vault_lock
    max_days = max(local.backup.daily_days, local.backup.monthly_days)
  }
  tags = var.tags
}

module "backup" {
  count  = local.backup == null ? 0 : 1
  source = "../aws-backup"
  vault = {
    name      = local.backup.vault
    key_alias = local.backup.vault_key_alias
    lock      = local.backup.vault_lock
    max_days  = max(local.backup.daily_days, local.backup.monthly_days)
  }
  plan          = local.backup
  copy_to       = local.copy_to
  restore_tests = { for n, d in module.postgres : replace(n, "-", "_") => d.restore_test }
  tags          = var.tags
}
