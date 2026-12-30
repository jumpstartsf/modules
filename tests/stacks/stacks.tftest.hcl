# Applies the AWS modules against a mocked provider: no AWS account needed.
# Checks wiring, counts and SCP sizes, not AWS-side behaviour.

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
  mock_resource "aws_codeconnections_connection" {
    defaults = {
      arn               = "arn:aws:codeconnections:us-west-2:111111111111:connection/00000000-0000-0000-0000-000000000000"
      connection_status = "AVAILABLE"
    }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  override_data {
    target = module.bootstrap.data.aws_caller_identity.current
    values = { account_id = "000000000000" }
  }
  override_data {
    target = module.security_services.data.aws_caller_identity.admin
    values = { account_id = "222222222222" }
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
  mock_resource "aws_backup_logically_air_gapped_vault" {
    defaults = { arn = "arn:aws:backup:us-west-2:222222222222:backup-vault:mock-airgapped-vault" }
  }
  mock_resource "aws_wafv2_web_acl" {
    defaults = { arn = "arn:aws:wafv2:us-west-2:111111111111:regional/webacl/mock-waf/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_lb_listener_rule" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111111111111:listener-rule/app/mock/0123456789abcdef/0123456789abcdef/0123456789abcdef" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock-logs-bucket" }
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
  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:us-west-2:111111111111:function:mock" }
  }
  mock_resource "aws_sfn_state_machine" {
    defaults = { arn = "arn:aws:states:us-west-2:111111111111:stateMachine:mock-sfn" }
  }
  mock_resource "aws_dynamodb_table" {
    defaults = { arn = "arn:aws:dynamodb:us-west-2:111111111111:table/mock" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-west-2:111111111111:rule/mock" }
  }
  mock_resource "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::000000000000:oidc-provider/token.actions.githubusercontent.com" }
  }
  override_data {
    target = module.sso.data.aws_ssoadmin_instances.this
    values = {
      arns               = ["arn:aws:sso:::instance/ssoins-0000000000000000"]
      identity_store_ids = ["d-0000000000"]
    }
  }
  mock_resource "aws_ssoadmin_permission_set" {
    defaults = {
      arn = "arn:aws:sso:::permissionSet/ssoins-0000000000000000/ps-0000000000000000"
    }
  }
  mock_resource "aws_organizations_organizational_unit" {
    defaults = { id = "ou-abcd-12345678" }
  }
  mock_resource "aws_organizations_account" {
    defaults = { id = "111111111111" }
  }
  mock_resource "aws_organizations_policy" {
    defaults = { id = "p-12345678" }
  }
  mock_resource "aws_identitystore_group" {
    defaults = { group_id = "9067c2a1-0000-4000-8000-000000000001" }
  }
  mock_resource "aws_identitystore_user" {
    defaults = { user_id = "9067c2a1-0000-4000-8000-000000000002" }
  }
  mock_resource "aws_organizations_organization" {
    defaults = {
      roots             = [{ id = "r-root", arn = "arn:aws:organizations::000000000000:root/o-test/r-root", name = "Root", policy_types = [] }]
      master_account_id = "000000000000"
    }
  }
}

# The five-minute waits for a new sandbox account's boundary.
mock_provider "time" {}

# The management account and the backup copy region, mocked the same way.
mock_provider "aws" {
  alias = "mgmt"
  override_data {
    target = module.log_archive.data.aws_caller_identity.mgmt
    values = { account_id = "000000000000" }
  }
  override_data {
    target = module.security_services.data.aws_caller_identity.mgmt
    values = { account_id = "000000000000" }
  }
}

mock_provider "aws" {
  alias = "dr"
  mock_resource "aws_backup_vault" {
    defaults = { arn = "arn:aws:backup:us-east-2:111111111111:backup-vault:aws-prod-app-dr-vault" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-2:111111111111:key/00000000-0000-0000-0000-000000000000" }
  }
}

run "acme_applies" {
  command = apply

  assert {
    condition     = output.trail != null
    error_message = "Every scale but free has the org trail."
  }
  assert {
    condition     = join(",", output.root_signin.regions) == "us-east-1,us-east-2,us-west-2" && length(output.root_signin.emails) == 1 && output.root_signin.jumpstart
    error_message = "A root sign-in alerts from each region AWS may record it in, by email and to Jumpstart."
  }
  assert {
    condition     = output.siem == null
    error_message = "The SIEM is an add-on: off unless its switch is on."
  }
  assert {
    condition     = output.evidence.bucket == null && output.evidence.role_arn == null && output.evidence.reader == null
    error_message = "SOC 2 readiness leaves the evidence locker off."
  }
  assert {
    condition     = join(",", output.guardduty.regions) == "us-west-2" && length(output.guardduty.admin_detectors) == 1 && length(output.guardduty.mgmt_detectors) == 1
    error_message = "GuardDuty has a detector in security-audit and the management account in each allowed region."
  }
  assert {
    condition     = length(output.guardduty.protections) == 0
    error_message = "No GuardDuty protection plan is on unless named."
  }

  assert {
    condition = output.networks == {
      prod = { cidr = "10.10.0.0/16", data_subnets = 3, public_tasks = true }
      dev  = { cidr = "10.20.0.0/16", data_subnets = 2, public_tasks = true }
    }
    error_message = "Each env has its own network, which its load balancer, containers and databases run in."
  }
  assert {
    condition     = output.services["prod/api"] == "aws-prod-api-svc" && output.services["dev/api"] == "aws-dev-api-svc"
    error_message = "Acme's api runs as an ECS service in dev and prod."
  }
  assert {
    condition     = output.release_pull == { "dev/api" = 1 }
    error_message = "Only dev's registry, where release images come from, lets prod's deploy role pull."
  }
  assert {
    condition     = output.databases["prod/main"] == "aws-prod-main-rds"
    error_message = "Acme's main database exists per env."
  }
  assert {
    condition     = output.caches["prod/main"] == "aws-prod-main-redis" && output.caches["dev/main"] == "aws-dev-main-redis"
    error_message = "Acme's main cache exists per env."
  }
  assert {
    condition     = output.state_bucket == "aws-mgmt-tfstate-000000000000-s3"
    error_message = "The state bucket is named aws-mgmt-tfstate-<account id>-s3."
  }
  assert {
    condition     = join(",", output.trusted_subjects.apply) == "repo:acme/app:environment:infra" && join(",", output.trusted_subjects.release) == "repo:acme/app:environment:infra-prod"
    error_message = "The management account's apply role (it holds all state) trusts only main's apply environment. A release has a role of its own."
  }
  assert {
    condition     = join(",", output.ci_apply_subjects["prod"]) == "repo:acme/app:environment:infra-prod" && join(",", output.ci_apply_subjects["dev"]) == "repo:acme/app:environment:infra"
    error_message = "prod's apply role trusts only infra-prod (release tags); dev's only infra (main)."
  }
  assert {
    condition     = contains(output.trusted_subjects.plan, "repo:acme/app:pull_request")
    error_message = "The plan role trusts pull requests."
  }
  assert {
    condition     = length(output.plan_workflows) == 2 && alltrue([for w in output.plan_workflows : can(regex("^jumpstartsf/reusable-workflows/\\.github/workflows/(terraform-plan|drift-report)\\.yml@refs/tags/v\\*$", w))])
    error_message = "The plan role trusts only the plan and drift workflows, at a release tag."
  }
  assert {
    condition     = jsonencode(distinct(values(output.apply_workflows))) == jsonencode([["jumpstartsf/reusable-workflows/.github/workflows/terraform-apply.yml@refs/tags/v*"]])
    error_message = "The apply and release roles trust only the apply workflow, at a release tag."
  }
  assert {
    condition     = alltrue([for k, v in output.scp_bytes : v < 5120])
    error_message = "Every SCP must stay under the 5,120-byte AWS limit."
  }
  assert {
    condition     = output.monitoring.member_role == "aws-org-jumpstart-monitor-role" && output.monitoring.links_to_sink && join(",", output.monitoring.forwards) == "alarms,guardduty,health"
    error_message = "Acme's monitoring StackSet carries the read role, the OAM link and the alert rule."
  }
  assert {
    condition     = output.monitoring.template_bytes < 51200
    error_message = "A StackSet template body passed inline must stay under 51,200 bytes."
  }
  assert {
    condition     = output.account_ids["mgmt"] == "000000000000"
    error_message = "The management account maps to the organization's master account."
  }
  assert {
    condition     = output.ci_stacksets == { dev = "aws-dev-terraform-ci-stackset", prod = "aws-prod-terraform-ci-stackset", security = "aws-security-terraform-ci-stackset" }
    error_message = "Each member scope gets one CI StackSet."
  }
  assert {
    condition     = output.ci_role_arns["mgmt"].apply == "arn:aws:iam::000000000000:role/aws-mgmt-terraform-apply-role" && endswith(output.ci_role_arns["prod-workloads"].plan, ":role/aws-prod-terraform-plan-role")
    error_message = "CI role ARNs follow aws-<scope>-terraform-<plan|apply>-role."
  }
  assert {
    condition     = length(output.account_ids) == 8
    error_message = "Acme has mgmt, security-audit, two workload accounts and four people's sandboxes; no network account without the hub."
  }
  assert {
    condition     = contains(keys(output.permission_set_arns), "aws-prod-admin-ps") && contains(keys(output.permission_set_arns), "aws-dev-developer-ps")
    error_message = "Break-glass and developer permission sets exist."
  }
  assert {
    condition     = contains(keys(output.group_ids), "aws-prod-readonly")
    error_message = "Access groups are created in Identity Center."
  }
}

# A client in two regions: roles in the primary, the rule and a link in both.
run "monitoring_in_two_regions" {
  command   = apply
  state_key = "monitoring-regions"
  variables {
    config_file = "../../modules/config/tests/fixtures/monitoring-regions.yaml"
  }

  assert {
    condition     = join(",", output.guardduty.regions) == "eu-west-1,us-west-2" && length(output.guardduty.admin_detectors) == 2
    error_message = "GuardDuty runs in every allowed region."
  }
  assert {
    condition     = join(",", output.monitoring.regions) == "us-west-2,eu-west-1" && join(",", output.monitoring.link_regions) == "eu-west-1,us-west-2"
    error_message = "The StackSet goes to the primary first, then every other allowed region, with a link wherever there is a sink."
  }
  assert {
    condition     = jsondecode(output.monitoring_template).Resources.LinkEuWest1.Condition == "InEuWest1" && jsondecode(output.monitoring_template).Resources.MonitorRole.Condition == "IsPrimary"
    error_message = "IAM roles are made in the primary only; each other region links to its own sink."
  }
  assert {
    condition     = output.monitoring.template_bytes < 51200
    error_message = "A StackSet template body passed inline must stay under 51,200 bytes."
  }
}

# Jumpstart's own org: the hub every client's monitoring links to.
run "monitoring_hub_applies" {
  command   = apply
  state_key = "monitoring-hub"
  variables {
    config_file = "../../modules/config/tests/fixtures/monitoring-hub.yaml"
  }

  assert {
    condition     = output.monitoring_hub["acme"].external_id == "jumpstart-acme-0001" && length(output.monitoring_hub) == 2
    error_message = "The hub knows each client's external ID."
  }
  assert {
    condition     = join(",", sort(keys(output.monitoring_sinks))) == "us-east-1,us-west-2"
    error_message = "The hub has one OAM sink per listed region."
  }
  assert {
    condition     = output.monitoring == null
    error_message = "The hub's own org isn't monitored unless it turns monitoring on."
  }
  assert {
    condition     = output.monitoring_console.issuer == "https://console.jumpstart.example/api/public/oidc" && output.monitoring_console.topic_arn != null
    error_message = "With the console on, the hub has a role the console's OIDC tokens sign in to."
  }
  assert {
    condition     = output.monitoring_console.github_key_arn != null
    error_message = "With github_app_key, the hub has a key that signs as the API's GitHub App."
  }
}

# Its own state: in a shared one the switch from RDS to Aurora would plan to
# destroy the RDS databases, which prevent_destroy (rightly) refuses.
run "lean_applies" {
  command   = apply
  state_key = "lean"
  variables {
    config_file = "../../modules/config/tests/fixtures/lean.yaml"
  }

  assert {
    condition     = output.databases["dev/main"] == "aws-dev-main-rds" && output.services["prod/web"] == "aws-prod-web-svc"
    error_message = "The lean setup builds an Aurora Serverless database and the web service in each env."
  }
  assert {
    condition     = join(",", output.trusted_subjects.apply) == "repo:test/app:ref:refs/heads/main,repo:test/app:ref:refs/tags/v*" && length(output.apply_workflows.apply) == 0 && length(output.apply_workflows.release) == 1 && join(",", output.trusted_subjects.release) == "repo:test/app:ref:refs/tags/v*" && join(",", output.ci_apply_subjects["prod"]) == "repo:test/app:ref:refs/tags/v*"
    error_message = "On GitHub Free the apply roles trust main, and prod's only release tags."
  }
}

# The free scale: no org trail, the archive bucket still there for later.
run "free_applies" {
  command   = apply
  state_key = "free"
  variables {
    config_file = "../../modules/config/tests/fixtures/free.yaml"
  }

  assert {
    condition     = output.trail == null && output.mgmt_trail != null && length(output.log_buckets) == 2
    error_message = "Free logs the management account, and not the whole organization."
  }
  assert {
    condition     = output.guardduty == null
    error_message = "Free has no GuardDuty."
  }
  assert {
    condition     = length(output.sandbox) == 0 && length(output.sandbox_assignments) == 0 && output.sandbox_cleanup == null
    error_message = "Free has no sandbox accounts."
  }
  assert {
    condition     = output.services["prod/web"] == "aws-prod-web-svc"
    error_message = "Free still runs the app stack like startup."
  }
}

run "enterprise_applies" {
  command   = apply
  state_key = "enterprise"
  variables {
    config_file = "../../modules/config/tests/fixtures/enterprise.yaml"
  }

  assert {
    condition     = output.backup_vaults["prod"] == "aws-prod-app-vault" && output.backup_vaults["central"] == "aws-security-backup-vault" && output.backup_vaults["prod-dr"] == "aws-prod-app-dr-vault"
    error_message = "Enterprise backs prod up into its vault, the air-gapped vault and the second region."
  }
  assert {
    condition     = alltrue([for k, v in output.scp_bytes : v < 5120]) && contains(keys(output.scp_bytes), "data-perimeter-rcp") && contains(keys(output.scp_bytes), "suspended")
    error_message = "The Suspended SCP and the data perimeter RCP exist and fit the 5,120-byte limit."
  }
  assert {
    condition     = contains(keys(output.ci_stacksets), "shared") && contains(keys(output.ci_stacksets), "security")
    error_message = "Hub mode's shared-network account gets CI roles too."
  }
  assert {
    condition     = length(output.account_ids) == 7
    error_message = "Enterprise has mgmt, security-audit, security-backup, shared-network, two workload accounts and one person's sandbox."
  }
  assert {
    condition     = output.services["prod/api"] == "aws-prod-api-svc"
    error_message = "The blue-green service applies."
  }
  assert {
    condition     = !output.networks["prod"].public_tasks
    error_message = "In hub mode containers run in private subnets."
  }
}

# The hybrid runner package: CodeBuild runners in shared-ci, webhooks on.
run "runners_applies" {
  command   = apply
  state_key = "runners"
  variables {
    config_file = "../../modules/config/tests/fixtures/runners.yaml"
  }

  assert {
    condition     = output.ci_runner_projects.light == "codebuild-aws-shared-ci-light-cb-$${{ github.run_id }}-$${{ github.run_attempt }}"
    error_message = "The light class gets a CodeBuild Lambda project."
  }
  assert {
    condition     = contains(keys(output.account_ids), "shared-ci")
    error_message = "The hybrid package creates the shared-ci account."
  }
}

# SOC 2 enforced with two GuardDuty protection plans, in two regions.
run "soc2_enforced_applies" {
  command   = apply
  state_key = "soc2"
  variables {
    config_file = "../../modules/config/tests/fixtures/soc2-enforced.yaml"
  }

  assert {
    condition     = join(",", output.guardduty.protections) == "RDS_LOGIN_EVENTS,S3_DATA_EVENTS" && length(output.guardduty.admin_detectors) == 2
    error_message = "The named protection plans are on, in both regions."
  }
  assert {
    condition     = output.evidence.bucket != null && output.evidence.role_arn != null && output.evidence.reader != null
    error_message = "Enforced, the log archive adds the evidence locker and its writer role."
  }
}

# The SIEM add-on (docs/siem.md) in the log account.
run "siem_applies" {
  command   = apply
  state_key = "siem"
  variables {
    config_file = "../../modules/config/tests/fixtures/siem.yaml"
  }
  override_data {
    target = module.log_archive.module.siem[0].data.aws_caller_identity.current
    values = { account_id = "111111111111" }
  }

  assert {
    condition = output.siem.functions == {
      collect = "aws-security-siem-collect-fn"
      detect  = "aws-security-siem-detect-fn"
      search  = "aws-security-siem-search-fn"
      webhook = "aws-security-siem-webhook-fn"
    }
    error_message = "The log archive adds the SIEM's four functions."
  }
  assert {
    condition     = output.siem.search_role_arn != null && output.siem.webhook_url != null
    error_message = "With the role Jumpstart's app searches through, and the webhook URL for GitHub."
  }
}

# Sandbox accounts: one per person, each assigned to its owner only. Left is
# suspended but had an account, which stays with its budget and no assignment.
run "sandbox_applies" {
  command   = apply
  state_key = "sandbox"
  variables {
    config_file = "../../modules/config/tests/fixtures/sandbox.yaml"
  }
  override_data {
    target = module.organization.data.aws_organizations_organization.current
    values = { accounts = [
      { id = "333333333333", arn = "", name = "test-sandbox-left", email = "aws+test-sandbox-left@test.example", status = "ACTIVE", state = "ACTIVE", joined_method = "CREATED", joined_timestamp = "" },
      { id = "444444444444", arn = "", name = "test-sandbox-out", email = "aws+test-sandbox-out@test.example", status = "SUSPENDED", state = "SUSPENDED", joined_method = "CREATED", joined_timestamp = "" },
    ] }
  }

  assert {
    condition     = join(",", keys(output.sandbox)) == "sandbox-ana-ruiz,sandbox-big2,sandbox-left,sandbox-sal"
    error_message = "Active people get an account, a suspended person's open one stays, and a closed one is left alone."
  }
  assert {
    condition     = output.sandbox["sandbox-left"] == { owner = "left@test.example", active = false, budget_usd = 75 }
    error_message = "A former owner's account keeps its budget."
  }
  assert {
    condition     = output.sandbox_assignments == { sandbox-ana-ruiz = "ana.ruiz@test.example", sandbox-big2 = "big@test.example", sandbox-sal = "sal@test.example" }
    error_message = "Each account is assigned to its owner alone."
  }
  assert {
    condition     = contains(keys(output.scp_bytes), "sandbox")
    error_message = "The Sandbox OU has its isolation SCP."
  }
  assert {
    condition     = output.sandbox_cleanup.role_name == "aws-sandbox-cleanup-role" && output.scp_bytes["sandbox"] < 5120
    error_message = "The nightly cleanup has its role, and the SCP that protects it fits."
  }
}

# Turned off with an account still open: the OU and the account stay.
run "sandbox_off_keeps_accounts" {
  command   = apply
  state_key = "sandbox-off"
  variables {
    config_file = "../../modules/config/tests/fixtures/sandbox-off.yaml"
  }
  override_data {
    target = module.organization.data.aws_organizations_organization.current
    values = { accounts = [
      { id = "333333333333", arn = "", name = "test-sandbox-a", email = "aws+test-sandbox-a@test.example", status = "ACTIVE", state = "ACTIVE", joined_method = "CREATED", joined_timestamp = "" },
    ] }
  }

  assert {
    condition     = output.sandbox["sandbox-a"].active == false && length(output.sandbox_assignments) == 0 && contains(keys(output.scp_bytes), "sandbox")
    error_message = "Turning the sandbox off takes access away and keeps the accounts in their OU."
  }
}
