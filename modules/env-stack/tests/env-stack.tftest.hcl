# Applies the stack against a mocked AWS and Cloudflare: no accounts needed.
# Checks how the parts are joined, not what AWS or Cloudflare do with them.

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names    = ["us-west-2a", "us-west-2b", "us-west-2c", "us-west-2d"]
      zone_ids = ["usw2-az2", "usw2-az1", "usw2-az3", "usw2-az4"]
    }
  }
  mock_ephemeral "aws_secretsmanager_random_password" {
    defaults = { random_password = "xxxxxxxxxxxxxxxx" }
  }
  mock_ephemeral "aws_secretsmanager_secret_version" {
    defaults = { secret_string = "xxxxxxxxxxxxxxxx" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock-role" }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111111111111:loadbalancer/app/mock/0123456789abcdef" }
  }
  mock_resource "aws_lb_listener" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111111111111:listener/app/mock/0123456789abcdef/0123456789abcdef" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111111111111:targetgroup/mock/0123456789abcdef" }
  }
  mock_resource "aws_ecs_cluster" {
    defaults = { arn = "arn:aws:ecs:us-west-2:111111111111:cluster/mock" }
  }
  mock_resource "aws_ecr_repository" {
    defaults = {
      arn            = "arn:aws:ecr:us-west-2:111111111111:repository/mock"
      repository_url = "111111111111.dkr.ecr.us-west-2.amazonaws.com/mock"
    }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-west-2:111111111111:key/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:us-west-2:111111111111:mock-alerts-sns" }
  }
  mock_resource "aws_backup_vault" {
    defaults = { arn = "arn:aws:backup:us-west-2:111111111111:backup-vault:mock-vault" }
  }
  mock_resource "aws_wafv2_web_acl" {
    defaults = { arn = "arn:aws:wafv2:us-west-2:111111111111:regional/webacl/mock-waf/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_lb_listener_rule" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111111111111:listener-rule/app/mock/0123456789abcdef/0123456789abcdef/0123456789abcdef" }
  }
  mock_resource "aws_db_instance" {
    defaults = {
      arn     = "arn:aws:rds:us-west-2:111111111111:db:mock"
      address = "main.abc123.us-west-2.rds.amazonaws.com"
      master_user_secret = [{
        secret_arn    = "arn:aws:secretsmanager:us-west-2:111111111111:secret:rds-main-AbCdEf"
        kms_key_id    = "alias/aws/secretsmanager"
        secret_status = "active"
      }]
    }
  }
  mock_resource "aws_rds_cluster" {
    defaults = {
      arn             = "arn:aws:rds:us-west-2:111111111111:cluster:mock"
      endpoint        = "main.cluster-abc123.us-west-2.rds.amazonaws.com"
      reader_endpoint = "main.cluster-ro-abc123.us-west-2.rds.amazonaws.com"
      master_user_secret = [{
        secret_arn    = "arn:aws:secretsmanager:us-west-2:111111111111:secret:rds-main-AbCdEf"
        kms_key_id    = "alias/aws/secretsmanager"
        secret_status = "active"
      }]
    }
  }
  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:us-west-2:111111111111:certificate/00000000-0000-0000-0000-000000000000"
      domain_validation_options = [{
        domain_name           = "*.acme.com"
        resource_record_name  = "_check.acme.com."
        resource_record_type  = "CNAME"
        resource_record_value = "_proof.acm-validations.aws."
      }]
    }
  }
}

mock_provider "cloudflare" {
  mock_data "cloudflare_zone" {
    defaults = { id = "0123456789abcdef0123456789abcdef" }
  }
  mock_data "cloudflare_ip_ranges" {
    defaults = { ipv4_cidrs = ["173.245.48.0/20", "103.21.244.0/22"] }
  }
}

# The same account in a second region, for copies of backups.
mock_provider "aws" {
  alias = "dr"
  mock_resource "aws_backup_vault" {
    defaults = { arn = "arn:aws:backup:us-east-2:111111111111:backup-vault:mock-dr-vault" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-2:111111111111:key/00000000-0000-0000-0000-000000000000" }
  }
}

variables {
  account_ids = {
    mgmt            = "000000000001"
    security-audit  = "000000000002"
    security-backup = "000000000003"
    dev-workloads   = "000000000004"
    prod-workloads  = "000000000005"
    shared-network  = "000000000006"
  }
}

run "acme" {
  module { source = "../config" }
  variables { config_file = "../../examples/acme/jumpstart.yaml" }
}

run "prod" {
  state_key = "prod"
  command   = apply
  providers = {
    aws        = aws
    aws.dr     = aws.dr
    cloudflare = cloudflare
  }
  variables {
    env    = "prod"
    config = run.acme
  }

  assert {
    condition     = aws_acm_certificate.this[0].domain_name == "*.acme.com" && cloudflare_dns_record.certificate[0].name == "_check.acme.com" && cloudflare_dns_record.certificate[0].content == "_proof.acm-validations.aws" && !cloudflare_dns_record.certificate[0].proxied
    error_message = "The certificate covers every service, and is proved with a plain DNS record without the trailing dots."
  }
  assert {
    condition     = cloudflare_dns_record.service["api"].name == "api.acme.com" && cloudflare_dns_record.service["api"].proxied && cloudflare_dns_record.service["api"].content == module.platform[0].alb_dns_name
    error_message = "A service's address goes through Cloudflare to the load balancer."
  }
  assert {
    condition     = join(",", local.ingress_cidrs) == "103.21.244.0/22,173.245.48.0/20"
    error_message = "Only Cloudflare reaches prod's load balancer."
  }
  assert {
    condition     = local.network_logs == "aws-security-network-logs-000000000002-s3"
    error_message = "Flow logs and load balancer logs go to aws-log-archive's bucket."
  }
  assert {
    condition     = output.urls == { api = "https://api.acme.com" } && output.databases["main"].identifier == "aws-prod-main-rds" && output.caches["main"].identifier == "aws-prod-main-redis" && output.backup_vault == "aws-prod-app-vault"
    error_message = "The service, its database, its cache and the backup vault are all there."
  }
  assert {
    condition     = output.alerts_topic_arn != null && length(output.network.data_subnet_ids) == 3
    error_message = "Growth has alarms, and prod three zones."
  }
}

run "dev" {
  state_key = "dev"
  command   = apply
  providers = {
    aws        = aws
    aws.dr     = aws.dr
    cloudflare = cloudflare
  }
  variables {
    env    = "dev"
    config = run.acme
  }

  assert {
    condition     = aws_acm_certificate.this[0].domain_name == "*.dev.acme.com" && cloudflare_dns_record.service["api"].name == "api.dev.acme.com" && !cloudflare_dns_record.service["api"].proxied
    error_message = "Cloudflare's free certificate doesn't cover api.dev.acme.com, so its record points straight at the load balancer."
  }
  assert {
    condition     = join(",", local.ingress_cidrs) == "0.0.0.0/0" && length(data.cloudflare_ip_ranges.this) == 0
    error_message = "Without Cloudflare in front, visitors reach the load balancer themselves."
  }
  assert {
    condition     = one(module.service["api"].release_pull_principals) == "arn:aws:iam::000000000005:role/aws-prod-api-deploy-role"
    error_message = "Prod's deploy role may copy the images dev ran."
  }
}

# What the starter ships with: nothing listed yet, so nothing to build.
run "empty" {
  module { source = "../config" }
  variables { config_file = "tests/fixtures/empty.yaml" }
}

run "nothing_listed" {
  state_key = "nothing_listed"
  command   = apply
  providers = {
    aws        = aws
    aws.dr     = aws.dr
    cloudflare = cloudflare
  }
  variables {
    env    = "prod"
    config = run.empty
  }

  assert {
    condition     = output.network == null && output.urls == {} && output.backup_vault == null && length(aws_acm_certificate.this) == 0 && length(data.cloudflare_zone.this) == 0
    error_message = "With no service, database or cache there is no network, and Cloudflare isn't asked."
  }
}

run "data_config" {
  module { source = "../config" }
  variables { config_file = "tests/fixtures/data-only.yaml" }
}

run "data_only" {
  state_key = "data_only"
  command   = apply
  providers = {
    aws        = aws
    aws.dr     = aws.dr
    cloudflare = cloudflare
  }
  variables {
    env    = "dev"
    config = run.data_config
  }

  assert {
    condition     = output.network != null && length(module.platform) == 0 && length(aws_acm_certificate.this) == 0 && keys(output.databases) == ["main"] && keys(output.caches) == ["jobs"]
    error_message = "A database or a cache alone needs a network, and no load balancer."
  }
}

run "enterprise" {
  module { source = "../config" }
  variables { config_file = "../config/tests/fixtures/enterprise.yaml" }
}

run "hub_without_gateway" {
  state_key = "hub_without_gateway"
  command   = plan
  providers = {
    aws        = aws
    aws.dr     = aws.dr
    cloudflare = cloudflare
  }
  variables {
    env    = "prod"
    config = run.enterprise
  }
  expect_failures = [var.config]
}

run "three_config" {
  module { source = "../config" }
  variables { config_file = "tests/fixtures/three-services.yaml" }
}

run "three_services" {
  state_key = "three_services"
  command   = apply
  providers = {
    aws        = aws
    aws.dr     = aws.dr
    cloudflare = cloudflare
  }
  variables {
    env    = "prod"
    config = run.three_config
  }

  assert {
    condition     = output.network.task_subnet_ids == output.network.private_subnet_ids
    error_message = "In hub mode containers run in private subnets."
  }
  assert {
    condition     = local.copy_to[0] == "arn:aws:backup:us-west-2:000000000003:backup-vault:aws-security-backup-vault" && length(local.copy_to) == 2
    error_message = "Backups are copied to the backup account and to a second region."
  }
  assert {
    condition     = output.services["api"].priority == run.prod.services["api"].priority
    error_message = "Adding a service never renumbers the others."
  }
  assert {
    condition     = alltrue([for s in output.services : s.priority >= 1 && s.priority + 1000 <= 50000 && floor((s.priority - 1) / 1000) % 2 == 0]) && length(distinct([for s in output.services : s.priority])) == 3
    error_message = "Numbers fit AWS's limit and leave room for blue-green's."
  }
}

run "unknown_environment" {
  state_key = "unknown_environment"
  command   = plan
  providers = {
    aws        = aws
    aws.dr     = aws.dr
    cloudflare = cloudflare
  }
  variables {
    env    = "staging"
    config = run.acme
  }
  expect_failures = [var.config]
}
