# Run from modules/config:  terraform test

run "acme_example_is_valid" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.aws.accounts["prod-workloads"].name == "acme-prod-workloads"
    error_message = "Workload accounts are named <prefix>-<env>-workloads."
  }
  assert {
    condition     = output.aws.accounts["prod-workloads"].email == "aws+acme-prod-workloads@acme.com"
    error_message = "Account emails use plus-addressing."
  }
  assert {
    condition     = output.aws.accounts["prod-workloads"].ou == "Workloads/Prod"
    error_message = "Each env gets its own OU under Workloads."
  }
  assert {
    condition     = output.aws.accounts["mgmt"].create == false
    error_message = "The management account is never created."
  }
  assert {
    condition     = contains(output.aws.groups["aws-dev-developer"].members, "ana@acme.com")
    error_message = "Engineers are developers in dev."
  }
  assert {
    condition     = !contains(output.aws.groups["aws-dev-developer"].members, "old@acme.com")
    error_message = "Suspended people get no access."
  }
  assert {
    condition     = !contains(keys(output.aws.users), "sam@acme.com")
    error_message = "People with no AWS access get no Identity Center user."
  }
  assert {
    condition     = output.aws.permission_sets["aws-prod-admin-ps"].break_glass && !output.aws.permission_sets["aws-prod-admin-ps"].boundary
    error_message = "Prod admin is break-glass and not boundary-limited."
  }
  assert {
    condition     = output.aws.permission_sets["aws-prod-admin-ps"].session == "PT1H"
    error_message = "Protected admin sessions are short."
  }
  assert {
    condition     = output.aws.permission_sets["aws-dev-developer-ps"].iam_with_boundary && output.aws.permission_sets["aws-dev-developer-ps"].boundary
    error_message = "Developers may create bounded roles and are bounded themselves."
  }
  assert {
    condition     = output.aws.assignments["aws-security-audit/security-audit"].permission_set == "aws-security-audit-ps" && !contains(keys(output.aws.accounts), "security-logs")
    error_message = "One security account by default, covered by the security permission sets."
  }
  assert {
    condition     = output.aws.assignments["aws-mgmt-billing/mgmt"].permission_set == "aws-mgmt-billing-ps"
    error_message = "Billing lands on the management account."
  }
  assert {
    condition = (
      output.aws.permission_sets["aws-mgmt-admin-ps"].break_glass && output.aws.permission_sets["aws-mgmt-admin-ps"].session == "PT1H"
      && !output.aws.permission_sets["aws-mgmt-admin-ps"].boundary && length(output.aws.groups["aws-mgmt-admin"].members) == 0
    )
    error_message = "Admin on the management account always exists, empty until a grant, for an hour at a time."
  }
  assert {
    condition     = !contains(output.aws.permission_sets["aws-mgmt-view-ps"].policies, "ReadOnlyAccess") && contains(keys(output.google.groups), "team-org-admins")
    error_message = "Standing access to the management account can't open files, such as the Terraform state."
  }
  assert {
    condition     = !contains(output.aws.permission_sets["aws-prod-readonly-ps"].policies, "ReadOnlyAccess")
    error_message = "Read-only access to production shows no files, tables or logs."
  }
  assert {
    condition = (
      join(",", output.aws.groups["aws-prod-data"].members) == "lee@acme.com" && !contains(output.aws.groups["aws-prod-readonly"].members, "lee@acme.com")
      && contains(output.aws.groups["aws-prod-readonly"].members, "ana@acme.com") && output.aws.permission_sets["aws-prod-data-ps"].deny_secrets
    )
    error_message = "Only the admin team always sees production's files, tables and logs, and never its secrets."
  }
  assert {
    condition = one([
      for c in output.access.catalog : "${join("+", c.approvers)}/${c.max_days}"
      if c.system == "aws" && c.scope == "prod" && c.role == "data"
    ]) == "admin/7"
    error_message = "Reading production's data takes a grant from an admin, for a week at most."
  }
  assert {
    condition     = output.aws.root_signin.emails == null && output.aws.root_signin.event_bus_arn != null
    error_message = "A root sign-in emails the root address and reaches Jumpstart when monitoring is on."
  }
  assert {
    condition     = output.github.merge.squash_only && output.github.org == "acme"
    error_message = "Client github keys merge over defaults."
  }
  assert {
    condition     = output.google.users["old@acme.com"].suspended && !output.google.users["ana@acme.com"].suspended
    error_message = "Suspended people stay as suspended Workspace users."
  }
  assert {
    condition     = join(",", output.google.groups["team-engineers"].members) == "ana@acme.com,raj@acme.com"
    error_message = "People groups hold active members of the team only."
  }
  assert {
    condition     = join(",", output.google.groups["cf-shared-admin"].members) == "lee@acme.com" && join(",", output.google.groups["cf-shared-readonly"].members) == "kim@acme.com"
    error_message = "Cloudflare access groups come from the access matrix, where only admins change things."
  }
  assert {
    condition     = output.google.groups["aws-dev-developer"].email == "aws-dev-developer@acme.com" && output.google.groups["aws-dev-developer"].kind == "access"
    error_message = "AWS access groups exist in Workspace under the same name."
  }
  assert {
    condition     = length(output.aws.groups["aws-prod-admin"].members) == 0 && length(output.github.repos["app"].users) == 0
    error_message = "Lapsed grants give nothing."
  }

  # GitHub
  assert {
    condition     = output.github.teams["team-engineers"].permission == "push" && join(",", output.github.teams["team-engineers"].members) == "ana-ruiz,rajp"
    error_message = "GitHub teams follow the access matrix and people's github usernames."
  }
  assert {
    condition     = output.github.members["leechen"] == "admin" && output.github.members["kimlee"] == "member" && !contains(keys(output.github.members), "pat")
    error_message = "team-admin are org owners; people without GitHub access aren't members."
  }
  assert {
    condition     = output.github.repos["app"].teams["team-ops"] == "maintain" && output.github.repos["app"].visibility == "private"
    error_message = "Every managed repo gets each team at its matrix permission."
  }
  assert {
    condition     = contains(output.github.repos["app"].required_checks, "access / approval") && contains(output.github.repos["app"].required_checks, "secrets / scan")
    error_message = "The code repo requires the grant approval and secret scan checks."
  }
  assert {
    condition     = output.github.billing_email == "billing@acme.com"
    error_message = "The billing email defaults to billing@<domain>."
  }

  # Cloudflare
  assert {
    condition     = join(",", output.cloudflare.members["kim@acme.com"]) == "Administrator Read Only" && join(",", output.cloudflare.members["lee@acme.com"]) == "Administrator" && !contains(keys(output.cloudflare.members), "ana@acme.com")
    error_message = "Dashboard members are the people whose Cloudflare role has account roles."
  }
  assert {
    condition     = output.cloudflare.groups["cf-shared-apps"].email == "cf-shared-apps@acme.com" && contains(keys(output.google.groups), "cf-shared-readonly")
    error_message = "Every Cloudflare role is a Google group and an Access group."
  }

  # The default access policy
  assert {
    condition = one([
      for c in output.access.catalog : "${join("+", c.approvers)}/${c.max_days}"
      if c.system == "aws" && c.scope == "prod" && c.role == "admin"
    ]) == "admin/1"
    error_message = "Prod admin: team-admin approves, one day at most."
  }
  assert {
    condition = one([
      for c in output.access.catalog : "${join("+", c.approvers)}/${c.max_days}"
      if c.system == "aws" && c.scope == "prod" && c.role == "readonly"
    ]) == "admin/30"
    error_message = "scope: protected matches protected environments for any role."
  }
  assert {
    condition = join(",", distinct([
      for c in output.access.catalog : "${join("+", c.approvers)}/${c.max_days}" if c.system == "aws" && contains(["mgmt", "security"], c.scope) && c.role != "admin"
    ])) == "admin/1"
    error_message = "With strict, team-admin approves any role in the organization's and security's accounts, one day at most."
  }
  assert {
    condition = one([
      for c in output.access.catalog : "${join("+", c.approvers)}/${c.max_days}"
      if c.system == "aws" && c.scope == "dev" && c.role == "developer"
    ]) == "ops+admin/30"
    error_message = "The first matching rule wins."
  }
  assert {
    condition     = length([for c in output.access.catalog : c if c.system == "aws" && c.scope == "shared"]) == 0
    error_message = "Scopes with no accounts can't be granted."
  }
  assert {
    condition = one([
      for c in output.access.catalog : c.max_days
      if c.system == "github" && c.scope == "org" && c.role == "owner"
    ]) == 1 && length([for c in output.access.catalog : c if c.system == "google"]) == 5
    error_message = "GitHub owner and Google admin roles are in the catalog."
  }
  assert {
    condition     = output.access.logins["kimlee"] == "kim@acme.com"
    error_message = "GitHub logins map back to people."
  }
}

# A setup from before the tighter rules gets nothing taken away by an update.
run "without_strict_an_update_takes_nothing_away" {
  command = plan
  variables {
    config_file = "tests/fixtures/not-strict.yaml"
  }

  assert {
    condition     = length(output.ci.apply_workflows) == 0 && join(",", output.ci.apply_subjects) == "repo:acme/app:environment:infra,repo:acme/app:environment:infra-prod"
    error_message = "The apply roles trust what they always did: any job of the apply environments, a release's too."
  }
  assert {
    condition     = length(output.ci.release_workflows) == 1 && join(",", output.ci.release_subjects) == "repo:acme/app:environment:infra-prod"
    error_message = "The release role is there to switch to, and accepts only the apply workflow."
  }
  assert {
    condition     = output.github.repos["app"].tag_creation == "anyone" && output.github.release_tags_unguarded
    error_message = "Without a release app, tag creation stays open and the plan warns."
  }
  assert {
    condition     = join(",", output.google.groups["cf-shared-admin"].members) == "kim@acme.com,lee@acme.com"
    error_message = "ops keep Cloudflare admin."
  }
  assert {
    condition = one([
      for c in output.access.catalog : "${join("+", c.approvers)}/${c.max_days}" if c.system == "aws" && c.scope == "security" && c.role == "audit"
    ]) == "ops+admin/30"
    error_message = "Grants keep the approvers and length they had."
  }
}

run "own_apply_workflows" {
  command = plan
  variables {
    config_file = "tests/fixtures/own-apply-workflows.yaml"
  }

  assert {
    condition     = join(",", output.ci.apply_workflows) == "test/workflows/.github/workflows/terraform-apply.yml@refs/tags/v*" && join(",", output.ci.release_workflows) == join(",", output.ci.apply_workflows)
    error_message = "A client's own list counts without strict too."
  }
}

run "acme_golden_paths" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.apps.services["prod/api"].host == "api.acme.com" && output.apps.services["dev/api"].host == "api.dev.acme.com"
    error_message = "Prod serves <name>.<domain>; other envs <name>.<env>.<domain>."
  }
  assert {
    condition     = output.apps.services["prod/api"].scale.min == 2 && output.apps.services["dev/api"].scale.min == 1
    error_message = "env_overrides change one environment only."
  }
  assert {
    condition     = output.apps.services["prod/api"].service_name == "aws-prod-api-svc" && output.apps.services["prod/api"].target_group == "aws-prod-api-tg"
    error_message = "Service resources are named aws-<env>-<name>-<type>."
  }
  assert {
    condition     = join(",", output.apps.services["prod/api"].deploy_subjects) == "repo:acme/app:environment:prod"
    error_message = "A service deploys from its repo's GitHub environment named after the env."
  }
  assert {
    condition     = output.apps.databases["prod/main"].multi_az && output.apps.databases["prod/main"].deletion_protection && output.apps.databases["prod/main"].backup_retention_days == 14
    error_message = "Protected databases get a standby, deletion protection and longer backups."
  }
  assert {
    condition     = !output.apps.databases["dev/main"].multi_az && !output.apps.databases["dev/main"].deletion_protection
    error_message = "Dev databases stay cheap."
  }
  assert {
    condition     = output.apps.services["prod/api"].cache == "prod/main" && output.apps.caches["prod/main"].copies == 2 && output.apps.caches["prod/main"].final_snapshot
    error_message = "A protected cache has two copies and a last snapshot."
  }
  assert {
    condition     = output.apps.caches["dev/main"].copies == 1 && output.apps.caches["dev/main"].snapshot_days == 0 && output.apps.caches["dev/main"].eviction == "noeviction"
    error_message = "A dev cache is one node, and a full cache refuses new data."
  }
  assert {
    condition     = output.apps.platforms["prod"].public_tasks && output.apps.platforms["prod"].certificate_domain == "*.acme.com"
    error_message = "Without the hub there is no NAT, so tasks run in public subnets."
  }
}

run "rejects_missing_database" {
  command = plan
  variables {
    config_file = "tests/fixtures/missing-database.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_missing_cache" {
  command = plan
  variables {
    config_file = "tests/fixtures/missing-cache.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_bad_cache_settings" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-cache.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_unknown_status" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-status.yaml"
  }
  expect_failures = [output.client]
}

run "grants_expire" {
  command = plan
  variables {
    config_file = "tests/fixtures/grants.yaml"
  }

  assert {
    condition     = join(",", output.aws.groups["aws-prod-admin"].members) == "a@test.example"
    error_message = "Only the unexpired grant is a member of aws-prod-admin."
  }
  assert {
    condition     = output.github.repos["app"].users["a-one"] == "maintain" && output.github.repos["app"].users["b-two"] == "admin"
    error_message = "A repo grant gives that repo; the highest of a person's grants wins."
  }
  assert {
    condition     = output.github.repos["site"].users["b-two"] == "triage" && !contains(keys(output.github.repos["site"].users), "a-one")
    error_message = "A grant with scope org covers every managed repo."
  }
  assert {
    condition     = output.github.repos["site"].teams["team-engineers"] == "pull"
    error_message = "A repo's teams entry overrides the access matrix."
  }
  assert {
    condition     = output.github.members["a-one"] == "admin" && output.github.members["b-two"] == "member"
    error_message = "An org owner grant makes the person an owner."
  }
  assert {
    condition     = contains(output.google.groups["cf-shared-admin"].members, "b@test.example") && output.cloudflare.members["b@test.example"][0] == "Administrator"
    error_message = "A Cloudflare grant adds the person to the role's group and the dashboard."
  }
  assert {
    condition     = output.google.admin_assignments["help-desk/c@test.example"].role_name == "_HELP_DESK_ADMIN_ROLE" && length(output.google.admin_assignments) == 1
    error_message = "Active Google grants become role assignments; lapsed ones don't."
  }
  assert {
    condition     = join(",", output.access.grants[0].approver_logins) == "c-three,d-four" && output.access.grants[0].approvals == 2
    error_message = "Approvers come from the first matching rule's teams."
  }
  assert {
    condition     = join(",", output.access.grants[7].approver_logins) == "d-four"
    error_message = "The grantee never approves their own grant."
  }
}

run "management_account_admins" {
  command = plan
  variables {
    config_file = "tests/fixtures/org-admins.yaml"
  }

  assert {
    condition     = join(",", output.aws.groups["aws-mgmt-view"].members) == "a@test.example,b@test.example" && join(",", output.aws.groups["aws-mgmt-admin"].members) == "a@test.example"
    error_message = "Org admins always see the management account; an unexpired grant makes one an admin."
  }
  assert {
    condition     = output.access.grants[0].self_approval && join(",", output.access.grants[0].approver_logins) == "a-one"
    error_message = "The only approver confirms their own grant."
  }
  assert {
    condition     = !output.access.grants[1].self_approval && join(",", output.access.grants[1].approver_logins) == "a-one"
    error_message = "Someone else approves when there is someone else."
  }
  assert {
    condition     = join(",", output.aws.root_signin.emails) == "root@other.example,team-admin@test.example" && output.google.groups["team-admin"].external_mail && !output.google.groups["team-org-admins"].external_mail
    error_message = "A Google group that gets the root sign-in alert accepts AWS's mail."
  }
}

run "rejects_mgmt_admin_for_others" {
  command = plan
  variables {
    config_file = "tests/fixtures/mgmt-grant-outsider.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_standing_mgmt_readonly" {
  command = plan
  variables {
    config_file = "tests/fixtures/standing-mgmt-readonly.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_bad_root_signin_alert" {
  command = plan
  variables {
    config_file = "tests/fixtures/root-signin-bad.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_grant_longer_than_policy" {
  command = plan
  variables {
    config_file = "tests/fixtures/grant-too-long.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_grant_for_unknown_target" {
  command = plan
  variables {
    config_file = "tests/fixtures/grant-bad-target.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_bad_access_policy" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-policy.yaml"
  }
  expect_failures = [output.client]
}

run "custom_environments" {
  command = plan
  variables {
    config_file = "tests/fixtures/staging.yaml"
  }

  assert {
    condition     = output.aws.accounts["staging-workloads"].ou == "Workloads/Staging"
    error_message = "Extra environments get their own OU and account."
  }
  assert {
    condition     = contains(output.aws.protected_envs, "staging") && contains(keys(output.aws.permission_sets), "aws-staging-admin-ps")
    error_message = "Guardrails follow the protected flag, not the env name."
  }
  assert {
    condition     = contains(keys(output.aws.permission_sets), "aws-production-readonly-ps")
    error_message = "Permission sets are named aws-<env>-<role>-ps."
  }
}

run "releases_from_main_and_tags" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.releases.deploys_from == { dev = "main", prod = "release" } && output.releases.source_env == "dev"
    error_message = "Protected environments deploy from release tags, the rest from main, and the one main env is the source."
  }
  assert {
    condition     = output.apps.services["prod/api"].release_source.ecr_repository == "aws-dev-api-ecr"
    error_message = "prod copies its images from dev's registry."
  }
  assert {
    condition     = [for p in output.apps.services["dev/api"].release_pullers : p.deploy_role] == ["aws-prod-api-deploy-role"] && output.apps.services["dev/api"].ecr_keep_images == 100
    error_message = "dev's registry lets prod's deploy role pull, and keeps more images."
  }
  assert {
    condition     = jsonencode([output.github.repos["app"].environments["prod"].branches, output.github.repos["app"].environments["prod"].tags]) == jsonencode([[], ["v*"]])
    error_message = "The prod GitHub environment takes release tags only."
  }
  assert {
    condition     = jsonencode([output.github.repos["app"].environments["dev"].branches, output.github.repos["app"].environments["infra"].branches, output.github.repos["app"].environments["infra-prod"].tags]) == jsonencode([["main"], ["main"], ["v*"]])
    error_message = "dev and main's apply environment take main only; prod's apply environment takes release tags only."
  }
  assert {
    condition     = join(",", output.ci.apply_subjects) == "repo:acme/app:environment:infra" && join(",", output.ci.release_subjects) == "repo:acme/app:environment:infra-prod" && join(",", output.ci.release_state_keys) == "*/prod/*" && output.releases.infra_environments == { prod = "infra-prod" }
    error_message = "The management account's apply role trusts main's environment only. A release gets a role for prod's state."
  }
  assert {
    condition     = join(",", output.ci.stacksets["prod"].apply_subjects) == "repo:acme/app:environment:infra-prod" && join(",", output.ci.stacksets["dev"].apply_subjects) == "repo:acme/app:environment:infra" && join(",", output.ci.stacksets["security"].apply_subjects) == "repo:acme/app:environment:infra"
    error_message = "prod's account trusts only prod's apply environment, so nothing from main applies there."
  }
  assert {
    condition     = output.github.repos["app"].environments["dev"].account_variables["AWS_ACCOUNT_ID"] == "dev-workloads" && output.github.repos["app"].environments["dev"].variables["AWS_REGION"] == "us-west-2"
    error_message = "dev's environment carries its workload account and region, never a key."
  }
  assert {
    condition     = output.github.repos["app"].environments["prod"].variables["SOURCE_ENVIRONMENT"] == "dev" && output.github.repos["app"].environments["prod"].account_variables["SOURCE_AWS_ACCOUNT_ID"] == "dev-workloads" && output.github.repos["app"].environments["prod"].account_variables["AWS_ACCOUNT_ID"] == "prod-workloads"
    error_message = "prod's environment also names where released images come from."
  }
  assert {
    condition     = output.github.repos["app"].environments["infra"].account_variables["AWS_ACCOUNT_ID"] == "mgmt" && output.github.repos["app"].environments["infra-prod"].account_variables["AWS_ACCOUNT_ID"] == "mgmt" && output.github.repos["app"].account_variables["AWS_MGMT_ACCOUNT_ID"] == "mgmt"
    error_message = "Apply environments and the repo (for PR plans) carry the management account."
  }
  assert {
    condition     = contains(output.github.repos["app"].required_checks, "api ready")
    error_message = "Each service's PR gate is a required check on its repo."
  }
  assert {
    condition     = !output.github.release_tags_unguarded && output.github.repos["app"].tag_creation == "owners"
    error_message = "Without a release app, only organization owners create release tags."
  }
}

run "release_app_guards_tags" {
  command = plan
  variables {
    config_file = "tests/fixtures/releases.yaml"
  }

  assert {
    condition     = output.github.repos["web"].tag_creation == "apps" && jsonencode(output.github.repos["web"].tag_app_ids) == "[12345]" && !output.github.release_tags_unguarded
    error_message = "Once release_app_id is set, only that app creates release tags."
  }
  assert {
    condition     = output.apps.services["prod/worker"].release_source.env == "qa" && length(output.apps.services["dev/api"].release_pullers) == 0 && output.apps.services["dev/api"].ecr_keep_images == 30
    error_message = "releases.source_env picks the source; other main envs keep the usual registry."
  }
  assert {
    condition     = jsonencode(keys(output.github.repos["web"].environments)) == jsonencode(["access", "dev", "infra", "infra-prod", "prod", "qa", "release"])
    error_message = "The ci repo gets the apply environment, the access app's, one per environment its services deploy to, and the release environment."
  }
  assert {
    condition     = jsonencode(output.github.repos["web"].required_checks) == jsonencode(["access / approval", "secrets / scan", "api ready", "worker ready"])
    error_message = "The ci repo requires the grant approval and secret scan checks, and every service in the repo adds its ready check."
  }
}

# The GitHub access app's ID is known only once the app exists, so the github
# stack passes it in.
run "github_access_app_guards_tags" {
  command = plan
  variables {
    config_file    = "../../examples/acme/jumpstart.yaml"
    release_app_id = 6789
  }

  assert {
    condition     = output.github.repos["app"].tag_creation == "apps" && jsonencode(output.github.repos["app"].tag_app_ids) == "[6789]" && !output.github.release_tags_unguarded && output.releases.app_id == 6789
    error_message = "Only the GitHub access app creates release tags, wherever one deploys something."
  }
  assert {
    condition     = jsonencode(output.github.repos["app"].environments["release"].branches) == jsonencode(["main"])
    error_message = "The job that releases has an environment that takes main only."
  }
  assert {
    condition     = jsonencode(output.ci.github_access) == jsonencode({ name = "aws-mgmt-github-access", release_subjects = ["repo:acme/app:environment:release"], access_subjects = ["repo:acme/app:environment:access"], readers = [], partners = [], machines = {}, machine_labels = {}, portal = {}, siem_role = null })
    error_message = "Only the release and access environments' jobs may ask the app to release and to open access pull requests."
  }
}

run "own_release_app_comes_first" {
  command = plan
  variables {
    config_file    = "tests/fixtures/releases.yaml"
    release_app_id = 6789
  }

  assert {
    condition     = jsonencode(output.github.repos["web"].tag_app_ids) == "[12345]" && output.releases.app_id == 12345
    error_message = "github.release_app_id wins over the GitHub access app."
  }
}

run "immutable_oidc_subjects" {
  command = plan
  variables {
    config_file = "tests/fixtures/immutable-subjects.yaml"
  }

  assert {
    condition     = join(",", output.ci.plan_subjects) == "repo:test@111/app@222:pull_request,repo:test@111/app@222:ref:refs/heads/main"
    error_message = "With immutable subjects, the CI roles trust the repo's ID-based subject."
  }
  assert {
    condition     = join(",", output.ci.apply_subjects) == "repo:test@111/app@222:ref:refs/heads/main,repo:test@111/app@222:ref:refs/tags/v*"
    error_message = "Apply trusts main and release tags under the ID-based subject."
  }
  assert {
    condition     = output.ci.github_access.release_subjects == ["repo:test@111/app@222:ref:refs/heads/main"] && output.ci.github_access.access_subjects == ["repo:test@111/app@222:ref:refs/heads/main"]
    error_message = "On GitHub Free, main itself asks the GitHub access app, under the ID-based subject."
  }
  assert {
    condition     = output.apps.services["prod/api"].deploy_subjects == ["repo:test@111/app@222:ref:refs/tags/v*"]
    error_message = "A service in the code repo deploys under the ID-based subject."
  }
}

run "rejects_plan_workflow_without_a_tag" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-plan-workflows.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_apply_workflow_without_a_tag" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-apply-workflows.yaml"
  }
  expect_failures = [output.client]
}

run "releases_on_github_free" {
  command = plan
  variables {
    config_file = "tests/fixtures/releases-free.yaml"
  }

  assert {
    condition     = output.apps.services["prod/api"].deploy_subjects == ["repo:test/app:ref:refs/tags/v*"]
    error_message = "Without environments, prod's deploy role trusts release tags."
  }
  assert {
    condition     = output.apps.services["dev/api"].deploy_subjects == ["repo:test/app:ref:refs/heads/main"]
    error_message = "Without environments, dev's deploy role trusts main."
  }
  assert {
    condition     = length(output.github.repos["app"].environments) == 0
    error_message = "Free has no environments on private repos."
  }
  assert {
    condition     = join(",", output.ci.apply_subjects) == "repo:test/app:ref:refs/heads/main,repo:test/app:ref:refs/tags/v*" && join(",", output.ci.release_subjects) == "repo:test/app:ref:refs/tags/v*" && output.github.release_tags_unguarded && join(",", output.ci.stacksets["prod"].apply_subjects) == "repo:test/app:ref:refs/tags/v*" && join(",", output.ci.stacksets["dev"].apply_subjects) == "repo:test/app:ref:refs/heads/main"
    error_message = "Without environments, prod's apply role trusts release tags and the rest trust main. GitHub can't guard a private repo's tags there, and the plan says so."
  }
}

run "moving_from_github_free" {
  command = plan
  variables {
    config_file = "tests/fixtures/moving-from-free.yaml"
  }

  assert {
    condition = jsonencode([output.ci.apply_subjects, output.ci.release_subjects]) == jsonencode([
      ["repo:test/app:environment:infra", "repo:test/app:ref:refs/heads/main", "repo:test/app:environment:infra-prod", "repo:test/app:ref:refs/tags/v*"],
      ["repo:test/app:environment:infra-prod", "repo:test/app:ref:refs/tags/v*"],
    ])
    error_message = "During the move, the apply and release roles trust both the environments and what it trusted on Free."
  }
  assert {
    condition     = jsonencode(output.ci.stacksets["prod"].apply_subjects) == jsonencode(["repo:test/app:environment:infra-prod", "repo:test/app:ref:refs/tags/v*"]) && jsonencode(output.ci.stacksets["dev"].apply_subjects) == jsonencode(["repo:test/app:environment:infra", "repo:test/app:ref:refs/heads/main"])
    error_message = "During the move, prod still applies from releases only, and the rest from main only."
  }
  assert {
    condition     = jsonencode(output.apps.services["prod/api"].deploy_subjects) == jsonencode(["repo:test/app:environment:prod", "repo:test/app:ref:refs/tags/v*"]) && jsonencode(output.apps.services["dev/api"].deploy_subjects) == jsonencode(["repo:test/app:environment:dev", "repo:test/app:ref:refs/heads/main"])
    error_message = "During the move, services deploy with and without their environments."
  }
  assert {
    condition     = jsonencode(keys(output.github.repos["app"].environments)) == jsonencode(["access", "dev", "infra", "infra-prod", "prod", "release"])
    error_message = "The environments exist from the start of the move, so the workflows can switch to them."
  }
}

run "rejects_moving_from_free_on_free" {
  command = plan
  variables {
    config_file = "tests/fixtures/moving-from-free-bad.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_release_without_source" {
  command = plan
  variables {
    config_file = "tests/fixtures/release-no-source.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_released_service_missing_from_source" {
  command = plan
  variables {
    config_file = "tests/fixtures/release-service-without-source.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_bad_prefix" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-prefix.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_overlapping_cidrs" {
  command = plan
  variables {
    config_file = "tests/fixtures/overlap.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_standing_prod_admin" {
  command = plan
  variables {
    config_file = "tests/fixtures/standing-prod-admin.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_standing_prod_data_outside_the_admin_team" {
  command = plan
  variables {
    config_file = "tests/fixtures/standing-prod-data.yaml"
  }
  expect_failures = [output.client]
}

run "friendly_sign_in_names" {
  command = plan
  variables {
    config_file = "tests/fixtures/friendly-sign-in.yaml"
  }
  assert {
    condition = length(setsubtract([
      "Prod-RO", "Prod-Admin-RO", "Prod-Temporary-Admin", "EuProd-Temporary-Admin", "Dev-Admin", "Dev-Developer", "Dev-Customer-support",
      "Security-Admin", "Security-Audit", "Management-RO", "Management-Billing", "Management-Temporary-Admin", "Sandbox-Developer",
    ], keys(output.aws.permission_sets))) == 0 && length([for n in keys(output.aws.permission_sets) : n if startswith(n, "aws-")]) == 0
    error_message = "The AWS sign-in page shows what each choice is: ${join(", ", keys(output.aws.permission_sets))}."
  }
  assert {
    condition = (
      output.aws.assignments["aws-prod-data/prod-workloads"].permission_set == "Prod-Admin-RO" && contains(keys(output.google.groups), "aws-prod-data")
      && output.aws.sandbox.permission_set == "Sandbox-Developer" && output.apps.services["prod/api"].admin_permission_set == "Prod-Temporary-Admin"
    )
    error_message = "Groups keep their names, and everything that names a permission set follows."
  }
  assert {
    condition     = jsonencode(output.monitoring_hub.reader_permission_sets) == jsonencode(["Security-Admin"])
    error_message = "monitoring_hub finds a permission set by its technical name too."
  }
}

run "rejects_shared_sign_in_names" {
  command = plan
  variables {
    config_file = "tests/fixtures/friendly-sign-in-shared.yaml"
  }
  expect_failures = [output.client]
}

run "lean_setup_is_valid" {
  command = plan
  variables {
    config_file = "tests/fixtures/lean.yaml"
  }

  assert {
    condition     = output.network.mode == "vpc" && output.identity.provider == "cloud-identity-free"
    error_message = "Network mode and identity provider come from the client file."
  }
  assert {
    condition     = output.identity.service_account == "terraform@acme-terraform.iam.gserviceaccount.com"
    error_message = "The Terraform service account comes from the client file."
  }
  assert {
    condition     = !output.aws.security_services.guardduty && !output.aws.security_services.config
    error_message = "Every security service can be switched off per client."
  }
  assert {
    condition     = contains(output.aws.protected_envs, "prod") && contains(keys(output.aws.permission_sets), "aws-prod-admin-ps")
    error_message = "The lean setup keeps prod's guardrails."
  }
  assert {
    condition     = join(",", output.ci.apply_subjects) == "repo:test/app:ref:refs/heads/main,repo:test/app:ref:refs/tags/v*"
    error_message = "GitHub Free has no environments on private repos, so apply trusts main, and release tags for prod."
  }
  assert {
    condition     = output.apps.platforms["dev"].public_tasks
    error_message = "Without NAT (vpc mode), tasks need public subnets to pull images."
  }
  assert {
    condition     = output.apps.databases["dev/main"].acu.min == 0 && output.apps.databases["prod/main"].acu.min == 0.5
    error_message = "Aurora pauses in dev but never in a protected env."
  }
}

run "defaults_use_separate_vpcs" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.network.mode == "vpc" && output.aws.security_services.guardduty && output.aws.security_services.config
    error_message = "Growth: one VPC per env (no hub), GuardDuty and Config on."
  }
  assert {
    condition     = output.networks["prod"].vpc == "aws-prod-app-vpc" && output.networks["prod"].cidr == "10.10.0.0/16" && output.networks["prod"].azs == 3 && output.networks["dev"].azs == 2 && output.networks["prod"].flow_logs.prefix == "flow"
    error_message = "Each env's network has a name, addresses and zones, and flow logs from growth."
  }
  assert {
    condition     = !contains(keys(output.aws.accounts), "shared-network") && !contains(keys(output.aws.permission_sets), "aws-shared-admin-ps")
    error_message = "Without the hub there is no shared-network account and no permission set for it."
  }
  assert {
    condition     = join(",", output.ci.apply_subjects) == "repo:acme/app:environment:infra" && join(",", output.ci.release_subjects) == "repo:acme/app:environment:infra-prod"
    error_message = "On Team, the management account's apply role trusts only the apply environments: infra (main) and infra-prod (release tags)."
  }
  assert {
    condition     = contains(output.ci.plan_subjects, "repo:acme/app:pull_request")
    error_message = "Plan runs on pull requests."
  }
  assert {
    condition     = output.ci.accounts["prod-workloads"].apply_role == "aws-prod-terraform-apply-role" && output.ci.accounts["mgmt"].plan_role == output.ci.plan_role
    error_message = "Every account's CI roles are aws-<scope>-terraform-<plan|apply>-role, the management account's included."
  }
  assert {
    condition     = join(",", output.ci.stacksets["prod"].ous) == "Workloads/Prod" && join(",", output.ci.stacksets["security"].ous) == "Security" && !contains(keys(output.ci.stacksets), "mgmt")
    error_message = "One CI StackSet per member scope, aimed at the OUs holding its accounts."
  }
}

run "security_split_into_two_accounts" {
  command = plan
  variables {
    config_file = "tests/fixtures/security-split.yaml"
  }

  assert {
    condition     = output.aws.accounts["security-logs"].name == "test-security-logs" && contains(keys(output.aws.accounts), "security-audit")
    error_message = "A client can keep its logs in a separate account."
  }
  assert {
    condition     = contains(keys(output.aws.assignments), "aws-security-audit/security-logs")
    error_message = "Security permission sets follow every account in the security scope."
  }
}

run "hub_mode_adds_the_network_account" {
  command = plan
  variables {
    config_file = "tests/fixtures/hub.yaml"
  }

  assert {
    condition     = output.aws.accounts["shared-network"].ou == "Infrastructure" && contains(keys(output.aws.permission_sets), "aws-shared-admin-ps")
    error_message = "Hub mode creates the shared-network account and its admin permission set."
  }
  assert {
    condition     = !output.apps.platforms["dev"].public_tasks
    error_message = "With the hub's NAT, tasks run in private subnets."
  }
}

run "rejects_free_github_with_protected_env" {
  command = plan
  variables {
    config_file = "tests/fixtures/free-github-protected.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_inspection_without_hub" {
  command = plan
  variables {
    config_file = "tests/fixtures/inspection-without-hub.yaml"
  }
  expect_failures = [output.client]
}

# ---- Scale -------------------------------------------------------------------

run "startup_is_the_default" {
  command = plan
  variables {
    config_file = "tests/fixtures/lean.yaml"
  }

  assert {
    condition     = output.scale.name == "startup" && !output.scale.features.backup.plan
    error_message = "Without scale, a client runs the startup values."
  }
  assert {
    condition     = !output.apps.databases["prod/main"].multi_az && output.apps.databases["prod/main"].backup_retention_days == 7
    error_message = "Startup prod databases run in one AZ with 7 days of point-in-time recovery."
  }
  assert {
    condition     = output.apps.databases["prod/main"].customer_key && output.apps.databases["prod/main"].deletion_protection && !output.apps.databases["dev/main"].customer_key
    error_message = "Every scale encrypts protected databases with their own key and protects them from deletion."
  }
  assert {
    condition     = output.apps.services["prod/web"].scale.min == 1 && output.apps.services["prod/web"].deployment == "rolling"
    error_message = "Startup services start at one task and roll out in place."
  }
  assert {
    condition     = length(output.backup.envs) == 0 && output.backup.central_vault == null
    error_message = "Startup has no AWS Backup plan or vault."
  }
  assert {
    condition     = !contains(keys(output.aws.accounts), "security-backup") && output.aws.suspended_scp == null && output.aws.data_perimeter_rcp == null
    error_message = "Startup has no backup account, Suspended OU or data perimeter."
  }
  assert {
    condition     = output.aws.budget == null
    error_message = "Only free sets a budget by default."
  }
  assert {
    condition     = output.logs.retention_days == 365 && output.logs.lock_mode == "GOVERNANCE" && output.logs.account == "security-audit" && output.logs.org_trail && output.logs.record_calls == "aws-mgmt-github-access-"
    error_message = "Startup keeps a year of org logs from the org trail under a governance lock in security-audit."
  }
  assert {
    condition     = output.apps.services["prod/web"].alarms && output.apps.services["dev/web"].alarms && output.apps.platforms["prod"].alerts_topic == "aws-prod-app-alerts-sns"
    error_message = "Every scale has alarms that roll back a bad deploy, in every env."
  }
}

run "free_scale_costs_cents" {
  command = plan
  variables {
    config_file = "tests/fixtures/free.yaml"
  }

  assert {
    condition     = output.scale.name == "free" && !output.aws.security_services.guardduty && !output.logs.org_trail && output.logs.mgmt_trail
    error_message = "Free has no GuardDuty and no org trail, and still logs the management account."
  }
  assert {
    condition     = output.logs.account == "security-audit" && contains(keys(output.aws.accounts), "security-audit")
    error_message = "Free keeps the security-audit account and its archive."
  }
  assert {
    condition     = output.apps.services["prod/web"].alarms && output.apps.services["prod/web"].deployment == "rolling" && !output.apps.databases["prod/main"].multi_az
    error_message = "Free runs services and databases like startup."
  }
  assert {
    condition     = contains(output.aws.protected_envs, "prod") && contains(keys(output.aws.permission_sets), "aws-prod-admin-ps")
    error_message = "Free keeps prod's guardrails."
  }
  assert {
    condition     = output.aws.budget.limit_usd == 1 && output.aws.budget.emails == [output.aws.accounts["mgmt"].email]
    error_message = "Free has a $1 monthly cost budget that emails the management account's root address."
  }
}

run "rejects_data_events_without_trail" {
  command = plan
  variables {
    config_file = "tests/fixtures/data-events-without-trail.yaml"
  }
  expect_failures = [output.client]
}

run "growth_adds_backups_and_blue_green" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.apps.databases["prod/main"].multi_az && output.apps.databases["prod/main"].monitoring_seconds == 60 && output.apps.databases["prod/main"].backup_tag["backup"] == "jumpstart"
    error_message = "Growth prod databases get a standby, Enhanced Monitoring and the backup tag."
  }
  assert {
    condition     = !output.apps.databases["dev/main"].multi_az && length(output.apps.databases["dev/main"].backup_tag) == 0 && output.apps.databases["dev/main"].backup_retention_days == 7
    error_message = "Unprotected envs keep the startup values whatever the scale."
  }
  assert {
    condition     = keys(output.backup.envs) == ["prod"] && output.backup.envs["prod"].vault == "aws-prod-app-vault" && output.backup.central_vault == null
    error_message = "Growth backs up protected envs into their own vault, with no copies."
  }
  assert {
    condition     = output.apps.services["prod/api"].alarms && output.apps.platforms["prod"].alerts_topic == "aws-prod-app-alerts-sns" && output.apps.platforms["dev"].alerts_topic == "aws-dev-app-alerts-sns"
    error_message = "Alarms and their topic exist in every env."
  }
  assert {
    condition     = output.apps.services["prod/api"].deployment == "blue-green" && output.apps.services["prod/api"].alt_target_group == "aws-prod-api-alt-tg" && output.apps.platforms["prod"].deploy_infra_role == "aws-prod-app-ecsinfra-role" && output.apps.services["dev/api"].deployment == "rolling"
    error_message = "Growth deploys protected services blue-green; dev rolls."
  }
  assert {
    condition     = output.apps.platforms["prod"].container_insights == "enabled" && output.apps.platforms["dev"].container_insights == "disabled"
    error_message = "Container Insights runs in protected envs only."
  }
  assert {
    condition     = output.apps.services["prod/api"].log_retention == 90 && output.apps.services["dev/api"].log_retention == 30
    error_message = "Protected app logs follow features.logs.app_retention_days."
  }
  assert {
    condition     = contains(output.aws.top_ous, "Suspended") && contains(output.aws.top_ous, "Sandbox") && output.aws.suspended_scp == "aws-org-suspended-scp"
    error_message = "Growth adds the Suspended and Sandbox OUs."
  }
  assert {
    condition     = output.apps.platforms["prod"].access_logs.prefix == "alb/prod"
    error_message = "Growth sends load balancer logs to the archive."
  }
}

run "enterprise_turns_everything_on" {
  command = plan
  variables {
    config_file = "tests/fixtures/enterprise.yaml"
  }

  assert {
    condition     = output.aws.accounts["security-backup"].ou == "BusinessContinuity" && contains(keys(output.aws.accounts), "shared-network")
    error_message = "Enterprise adds the backup account and, through the hub, the network account."
  }
  assert {
    condition     = join(",", output.ci.stacksets["security"].ous) == "BusinessContinuity,Security" && join(",", output.ci.stacksets["shared"].ous) == "Infrastructure"
    error_message = "The backup and network accounts get CI roles through their scopes' StackSets."
  }
  assert {
    condition     = output.backup.central_vault.name == "aws-security-backup-vault" && output.backup.central_vault.max_days == 365
    error_message = "Enterprise copies backups into the air-gapped vault, kept as long as the longest rule."
  }
  assert {
    condition     = output.backup.envs["prod"].copy_region == "us-east-2" && output.backup.envs["prod"].region_vault == "aws-prod-app-dr-vault" && output.backup.envs["prod"].restore_test_plan == "aws_prod_app_restoretest"
    error_message = "Enterprise copies to a second region and tests restores."
  }
  assert {
    condition     = output.apps.services["prod/api"].scale.min == 3 && output.apps.services["prod/api"].scale.max == 3
    error_message = "The enterprise floor of 3 tasks raises a default max to match."
  }
  assert {
    condition     = output.apps.services["prod/api"].alt_target_group == "aws-prod-api-alt-tg" && output.apps.platforms["prod"].deploy_infra_role == "aws-prod-app-ecsinfra-role" && output.apps.services["dev/api"].alt_target_group == null
    error_message = "Blue-green in prod needs a second target group and the ECS infrastructure role; dev rolls."
  }
  assert {
    condition     = output.apps.platforms["prod"].waf_acl == "aws-prod-app-waf" && output.apps.platforms["dev"].waf_acl == null
    error_message = "WAF guards protected envs."
  }
  assert {
    condition     = output.apps.databases["prod/main"].insights == "advanced" && output.apps.databases["prod/main"].readers == 1 && output.apps.databases["prod/main"].backup_retention_days == 35
    error_message = "Enterprise databases get Advanced insights, a reader and 35 days of recovery."
  }
  assert {
    condition     = output.logs.lock_mode == "COMPLIANCE" && output.logs.retention_days == 2557 && output.logs.trail_data_events
    error_message = "Enterprise keeps 7 years of logs under a compliance lock."
  }
  assert {
    condition     = output.aws.data_perimeter_rcp == "aws-org-data-perimeter-rcp" && output.aws.cross_account_backup && contains(output.aws.top_ous, "PolicyStaging")
    error_message = "Enterprise adds the data perimeter, cross-account backup and the PolicyStaging OU."
  }
}

run "enterprise_switches_can_be_turned_off" {
  command = plan
  variables {
    config_file = "tests/fixtures/enterprise-overrides.yaml"
  }

  assert {
    condition     = output.network.mode == "vpc" && !contains(keys(output.aws.accounts), "shared-network")
    error_message = "The client's network mode wins over the scale's."
  }
  assert {
    condition     = output.apps.platforms["prod"].waf_acl == null && output.apps.services["prod/web"].deployment == "rolling" && output.apps.services["prod/web"].alt_target_group == null
    error_message = "Single switches override the scale."
  }
  assert {
    condition     = output.apps.services["prod/web"].scale.min == 2 && output.apps.services["prod/web"].scale.max == 4
    error_message = "The client's floor and the service's own max both apply."
  }
  assert {
    condition     = output.logs.lock_mode == "GOVERNANCE" && output.logs.retention_days == 400 && output.logs.trail_data_events
    error_message = "Log switches merge one by one."
  }
}

run "rejects_bad_feature_values" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-features.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_unknown_features" {
  command = plan
  variables {
    config_file = "tests/fixtures/unknown-feature.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_unknown_scale" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-scale.yaml"
  }
  expect_failures = [output.client]
}

run "sites_on_pages" {
  command = plan
  variables {
    config_file = "tests/fixtures/sites.yaml"
  }

  assert {
    condition     = output.apps.sites["web"].project == "test-web" && output.apps.sites["web"].owner == "test"
    error_message = "A site's Pages project is <prefix>-<name>, in the GitHub org."
  }
  assert {
    condition     = output.apps.sites["web"].host == "www.test.example" && !output.apps.sites["web"].previews
    error_message = "A site's own fields win over the golden path."
  }
  assert {
    condition     = output.apps.sites["web"].deploys_from == "main" && output.apps.sites["docs"].deploys_from == "release"
    error_message = "A site goes live on every push unless it deploys from releases."
  }
  assert {
    condition     = output.apps.sites["docs"].repo == "infra" && output.apps.sites["docs"].branch == "main" && output.apps.sites["docs"].build_command == "npm run build"
    error_message = "A site without a repo builds from ci.repo with the golden-path defaults."
  }
  assert {
    condition     = output.apps.sites["docs"].host == null && output.apps.sites["docs"].output_dir == "build" && output.apps.sites["docs"].root_dir == "docs"
    error_message = "A site without a host stays on pages.dev."
  }
}

run "rejects_site_outside_managed_repos" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-site.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_site_access_it_cant_give" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-site-access.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_unknown_site_deploys_from" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-site-deploys.yaml"
  }
  expect_failures = [output.client]
}

run "site_previews_protected_once_access_signs_in" {
  command = plan
  variables {
    config_file = "tests/fixtures/sites.yaml"
  }

  assert {
    condition     = output.apps.sites["web"].access == null
    error_message = "Without a Google sign-in a site gets no Access, and previews stay public."
  }
}

run "cloudflare_saml_sign_in" {
  command = plan
  variables {
    config_file = "tests/fixtures/saml.yaml"
  }

  assert {
    condition     = keys(output.ci.github_access.portal) == ["access-portal"] && length(output.ci.github_access.machines) == 0
    error_message = "The access portal's certificate is its own, and no runner's."
  }
  assert {
    condition     = output.cloudflare.sign_in == "saml"
    error_message = "google_saml signs Access in through SAML."
  }
  assert {
    condition     = output.cloudflare.saml_app.acs_url == "https://testco.cloudflareaccess.com/cdn-cgi/access/callback" && output.cloudflare.saml_app.entity_id == output.cloudflare.saml_app.acs_url
    error_message = "The SAML app's ACS URL and entity ID are the team's Access callback."
  }
  assert {
    condition     = contains(output.cloudflare.saml_app.groups, "cf-shared-admin") && contains(output.cloudflare.saml_app.groups, "team-admin")
    error_message = "The SAML app sends the Access groups and the people groups the portal admits."
  }
  assert {
    condition     = contains(output.cloudflare.portal.allow_groups, "team-engineers")
    error_message = "The portal admits people groups by name for SAML."
  }
}

run "oauth_sign_in_unchanged" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.cloudflare.sign_in == "oauth" && output.cloudflare.saml_app == null
    error_message = "A client with only an OAuth client keeps OAuth sign-in."
  }
}

run "rejects_bad_saml" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-saml.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_bad_service_account" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-service-account.yaml"
  }
  expect_failures = [output.client]
}

run "state_region_stays_when_primary_moves" {
  command = plan
  variables {
    config_file = "tests/fixtures/state-region.yaml"
  }

  assert {
    condition     = output.aws.state_region == "us-west-1" && output.aws.primary_region == "us-west-2"
    error_message = "The state bucket keeps its region when the primary moves."
  }
}

run "state_region_defaults_to_primary" {
  command = plan
  variables {
    config_file = "tests/fixtures/free.yaml"
  }

  assert {
    condition     = output.aws.state_region == output.aws.primary_region
    error_message = "Without client.regions.state, state lives in the primary region."
  }
}

run "monitoring_is_off_by_default" {
  command = plan
  variables {
    config_file = "tests/fixtures/free.yaml"
  }

  assert {
    condition     = output.monitoring == null && output.monitoring_hub == null && output.aws.monitoring == null
    error_message = "Jumpstart gets no access until a client turns monitoring on."
  }
}

run "acme_monitoring" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.monitoring.trusted_principal == "arn:aws:iam::999999999999:role/aws-security-monitoring-reader-role"
    error_message = "Client roles trust Jumpstart's reader role only, not its whole account."
  }
  assert {
    condition     = output.monitoring.hub_account_id == "999999999999"
    error_message = "aws-org needs the hub's account ID to keep it out of the StackSet when Jumpstart monitors itself."
  }
  assert {
    condition     = output.monitoring.console_principal == "arn:aws:iam::999999999999:role/aws-security-monitoring-console-role"
    error_message = "The GitHub access app lets in Jumpstart's own app, not the role staff can use."
  }
  assert {
    condition     = output.monitoring.role == "aws-org-jumpstart-monitor-role" && output.monitoring.mgmt_role == "aws-mgmt-jumpstart-monitor-role" && output.monitoring.mgmt_events_role == "aws-mgmt-jumpstart-events-role" && output.monitoring.mgmt_rule == "aws-mgmt-jumpstart-alerts-rule" && output.monitoring.stackset == "aws-org-jumpstart-monitoring-stackset"
    error_message = "Monitoring names follow aws-<env>-<name>-<type>."
  }
  assert {
    condition     = join(",", sort(keys(output.monitoring.forward))) == "alarms,guardduty,health" && output.monitoring.read_logs
    error_message = "By default alarms, GuardDuty findings and Health events are forwarded, and logs are readable."
  }
  assert {
    condition     = output.aws.jumpstart_role_pattern == "aws-*-jumpstart-*-role" && output.aws.monitoring.external_id == "jumpstart-acme-0001"
    error_message = "The AWS stacks get the monitoring settings and the role pattern the SCP protects."
  }
}

run "monitoring_hub_is_valid" {
  command = plan
  variables {
    config_file = "tests/fixtures/monitoring-hub.yaml"
  }

  assert {
    condition     = join(",", output.monitoring_hub.org_ids) == "o-acme000001,o-globex00001" && output.monitoring_hub.account == "security-monitoring"
    error_message = "The hub lists every client org and lives in the account named in config."
  }
  assert {
    condition     = output.monitoring_hub.reader_role == "aws-security-monitoring-reader-role"
    error_message = "The hub's reader role keeps the name every client trusts."
  }
  assert {
    condition     = join(",", output.monitoring_hub.regions) == "us-east-1,us-west-2" && output.monitoring_hub.primary_region == "us-west-2"
    error_message = "The hub has a sink per listed region and the bus in the primary."
  }
  assert {
    condition     = join(",", output.monitoring_hub.alert_emails) == "pager@oncall.example,team-ops@jumpstart.example"
    error_message = "Alert emails are lowercased and sorted for the topic's subscriptions."
  }
  assert {
    condition     = output.google.groups["team-ops"].external_mail && !output.google.groups["aws-security-admin"].external_mail
    error_message = "Only a group that receives alerts takes mail from outside the domain."
  }
  assert {
    condition     = output.aws.state_region == "us-west-1" && output.aws.primary_region == "us-west-2"
    error_message = "The state bucket keeps its region when the primary moves."
  }
}

run "rejects_bad_monitoring" {
  command = plan
  variables {
    config_file = "tests/fixtures/monitoring-bad.yaml"
  }
  expect_failures = [output.monitoring, output.monitoring_hub]
}

run "monitoring_in_every_region" {
  command = plan
  variables {
    config_file = "tests/fixtures/monitoring-regions.yaml"
  }

  assert {
    condition     = join(",", sort(keys(output.monitoring.sinks))) == "eu-west-1,us-west-2" && output.monitoring.sinks["eu-west-1"] == "arn:aws:oam:eu-west-1:999999999999:sink/def-456"
    error_message = "Each region links to the sink in that region."
  }
  assert {
    condition     = join(",", output.monitoring.regions) == "eu-west-1,us-west-2" && output.monitoring.primary_region == "us-west-2"
    error_message = "Alerts are forwarded from every allowed region; roles stay in the primary."
  }
  assert {
    condition     = jsonencode(output.ci.github_access.partners) == jsonencode([{ role_arn = output.monitoring.console_principal, external_id = "jumpstart-test-0001" }])
    error_message = "jumpstart.open_pull_requests lets in the console's one role, with this client's external ID."
  }
  assert {
    condition     = jsonencode(output.ci.github_access.readers) == jsonencode(output.ci.github_access.partners) && output.jumpstart.read_github
    error_message = "Opening pull requests takes reading."
  }
}

run "jumpstart_only_reads_github" {
  command = plan
  variables { config_file = "tests/fixtures/monitoring-reads-github.yaml" }
  assert {
    condition     = length(output.ci.github_access.partners) == 0 && jsonencode(output.ci.github_access.readers) == jsonencode([{ role_arn = output.monitoring.console_principal, external_id = "jumpstart-test-0001" }])
    error_message = "jumpstart.read_github lets the console's one role read, and open nothing."
  }
}

run "rejects_bad_region_sinks" {
  command = plan
  variables {
    config_file = "tests/fixtures/monitoring-regions-bad.yaml"
  }
  expect_failures = [output.monitoring, output.monitoring_hub]
}

run "monitoring_hub_console" {
  command = plan
  variables {
    config_file = "tests/fixtures/monitoring-hub.yaml"
  }

  assert {
    condition     = output.monitoring_hub.console.issuer == "https://console.jumpstart.example/api/public/oidc" && output.monitoring_hub.console.audience == "sts.amazonaws.com"
    error_message = "The console's issuer loses its trailing slash, to match the tokens' iss claim; the audience defaults to STS."
  }
  assert {
    condition     = output.monitoring_hub.console_role == "aws-security-monitoring-console-role" && output.monitoring_hub.console_topic == "aws-security-monitoring-console-sns"
    error_message = "Console names follow aws-<env>-<name>-<type>."
  }
  assert {
    condition     = output.monitoring_hub.console.github_key == 1 && output.monitoring_hub.github_key == "alias/aws-security-monitoring-github-kms"
    error_message = "github_app_key makes the key the API signs with as its GitHub App."
  }
}

run "primary_sink_only_by_default" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = join(",", keys(output.monitoring.sinks)) == "us-west-2"
    error_message = "A client with only sink_arn links its primary region alone."
  }
}

run "rejects_bad_monitoring_hub" {
  command = plan
  variables {
    config_file = "tests/fixtures/monitoring-hub-bad.yaml"
  }
  expect_failures = [output.monitoring, output.monitoring_hub]
}

run "jumpstart_is_managed_with_no_engineer_access_by_default" {
  command = plan
  variables {
    config_file = "tests/fixtures/free.yaml"
  }

  assert {
    condition     = output.jumpstart.mode == "managed" && !output.jumpstart.engineer_access && length(output.jumpstart.engineers) == 0
    error_message = "Engineer access is opt-in."
  }
}

run "engineers_hold_access_only_while_a_grant_runs" {
  command = plan
  variables {
    config_file = "tests/fixtures/engineers.yaml"
  }

  assert {
    condition     = join(",", output.jumpstart.engineers) == "e@test.example,f@test.example" && join(",", output.jumpstart.active_engineers) == "e@test.example"
    error_message = "An engineer is active only while one of their grants is unexpired."
  }
  assert {
    condition     = !output.google.users["e@test.example"].suspended && output.google.users["f@test.example"].suspended
    error_message = "A lapsed engineer's Google account is suspended."
  }
  assert {
    condition     = contains(output.aws.groups["aws-dev-readonly"].members, "e@test.example") && !contains(output.aws.groups["aws-dev-readonly"].members, "f@test.example")
    error_message = "The engineer's grant gives the access it names."
  }
  assert {
    condition     = contains(output.google.groups["cf-shared-readonly"].members, "e@test.example")
    error_message = "Engineer grants work in every system."
  }
  assert {
    condition     = join(",", output.access.grants[0].approvers) == "admin" && join(",", output.access.grants[0].approver_logins) == "c-three"
    error_message = "Only jumpstart.engineer_approvers approve an engineer's grant, whatever access_policy says."
  }
}

run "engineer_access_off_suspends_every_engineer" {
  command = plan
  variables {
    config_file = "tests/fixtures/engineers-off.yaml"
  }

  assert {
    condition     = length(output.jumpstart.active_engineers) == 0 && output.google.users["e@test.example"].suspended
    error_message = "Turning engineer access off suspends engineers, even with unexpired grants."
  }
  assert {
    condition     = !contains(output.aws.groups["aws-dev-readonly"].members, "e@test.example") && !contains(output.google.groups["cf-shared-readonly"].members, "e@test.example")
    error_message = "A suspended engineer's grants give nothing."
  }
}

run "self_managed_is_valid" {
  command = plan
  variables {
    config_file = "tests/fixtures/self-managed.yaml"
  }

  assert {
    condition     = output.jumpstart.mode == "self-managed" && output.monitoring == null && length(output.jumpstart.active_engineers) == 0
    error_message = "Self-managed gives Jumpstart nothing."
  }
  assert {
    condition     = length(output.ci.github_access.partners) == 0 && length(output.ci.github_access.readers) == 0
    error_message = "Nobody from outside may read GitHub or open pull requests."
  }
}

run "rejects_engineer_with_teams" {
  command = plan
  variables {
    config_file = "tests/fixtures/engineer-with-teams.yaml"
  }
  expect_failures = [output.jumpstart, output.monitoring]
}

run "rejects_access_in_self_managed_mode" {
  command = plan
  variables {
    config_file = "tests/fixtures/self-managed-bad.yaml"
  }
  expect_failures = [output.jumpstart, output.monitoring]
}

run "runners_default_sets_nothing" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }
  assert {
    condition     = output.runners.package == "github" && length(output.runners.labels) == 0 && output.runners.codebuild == null && output.runners.onprem == null
    error_message = "The default github package sets no runner labels and builds nothing."
  }
  assert {
    condition     = !contains(keys(output.github.repos.app.variables), "JUMPSTART_RUNNERS") && !contains(keys(output.aws.accounts), "shared-ci")
    error_message = "Without a runner package no repo gets JUMPSTART_RUNNERS and no shared-ci account is made."
  }
}

run "runners_onprem_waits_for_connected" {
  command = plan
  variables {
    config_file = "./tests/fixtures/runners-pending.yaml"
  }
  assert {
    condition     = length(output.runners.labels) == 0 && try(output.github.repos.app.variables.JUMPSTART_RUNNERS, null) == null
    error_message = "On-prem classes must stay on GitHub until onprem.connected is true."
  }
}

run "runners_hybrid" {
  command = plan
  variables {
    config_file = "tests/fixtures/runners.yaml"
  }
  assert {
    condition     = output.runners.labels.light == "codebuild-aws-shared-ci-light-cb-{0}-{1}" && output.runners.labels.terraform == "jumpstart-linux"
    error_message = "hybrid puts light jobs on CodeBuild and the on-prem classes on their pools."
  }
  assert {
    condition     = jsondecode(output.github.repos.app.variables.JUMPSTART_RUNNERS).light == output.runners.labels.light
    error_message = "Every managed repo gets the labels in JUMPSTART_RUNNERS."
  }
  assert {
    condition     = output.aws.accounts["shared-ci"].scope == "shared" && output.aws.accounts["shared-ci"].ou == "Infrastructure"
    error_message = "hybrid creates the shared-ci account in Infrastructure."
  }
  assert {
    condition     = join(",", output.runners.codebuild.repositories) == "app" && output.runners.codebuild.projects.light.compute_type == "BUILD_LAMBDA_1GB"
    error_message = "The CodeBuild runner serves the managed repos on Lambda compute."
  }
  assert {
    condition     = output.runners.onprem.pools.mac.memory_mb == 7168 && output.runners.onprem.pools.linux.max == 3 && output.runners.onprem.pools.mac.worker_labels.kind == "mac"
    error_message = "On-prem pools keep their sizes and worker labels for the bridge."
  }
}

run "runners_on_one_pc" {
  command = plan
  variables {
    config_file = "tests/fixtures/runners-pc.yaml"
  }
  assert {
    condition     = output.github.repos.app.variables.JUMPSTART_RUNNERS_FIRST_TRY == jsonencode({ check = "jumpstart-pc", plan = "jumpstart-pc" }) && !contains(keys(output.github.repos.app.variables), "JUMPSTART_RUNNERS")
    error_message = "A docker pool takes its classes on a run's first attempt without an Orchard controller; second attempts and applies stay on GitHub."
  }
  assert {
    condition     = length([for k in keys(output.github.repos.site.variables) : k if startswith(k, "JUMPSTART_RUNNERS")]) == 0
    error_message = "A public repo must never get an on-prem label: anyone can open a pull request there."
  }
  assert {
    condition     = output.runners.onprem.pools.pc.runtime == "docker" && output.runners.onprem.pools.pc.cpu == 2 && output.runners.onprem.pools.pc.memory_mb == 3072
    error_message = "A docker pool's containers are 2 CPUs and 3 GB by default."
  }
  assert {
    condition     = output.runners.onprem.machines.desktop.run == "docker run -d --name jumpstart-runner-controller --restart unless-stopped --stop-timeout 60 -v /var/run/docker.sock:/var/run/docker.sock -v \"$HOME/.jumpstart-runners:/config:ro\" jumpstart-runner-controller --org acme --app 1 --installation 2 --machine desktop --pool \"pc:cpu=2,memory_mb=3072,idle=2,max=3\""
    error_message = "Each machine gets the whole command that starts its controller. The app builds the same one (runCommand in its src/monitor/runners.ts)."
  }
  assert {
    condition     = endswith(output.runners.onprem.machines.mac.run, " --org acme --access \"<access>\" --machine mac --pool \"pc:cpu=2,memory_mb=3072,idle=1,max=1\"")
    error_message = "A machine's own max wins over the pool's, and idle never goes over it. One with a certificate signs in to the GitHub access app."
  }
  assert {
    condition     = output.runners.onprem.machines.mac.key == "docker run --rm -v \"$HOME/.jumpstart-runners:/config\" --entrypoint python3 jumpstart-runner-controller /app/machine.py new /config mac" && keys(output.ci.github_access.machines) == ["mac"]
    error_message = "A machine makes its own key, and AWS trusts the certificates in the file."
  }
  assert {
    condition     = jsonencode(output.ci.github_access.machine_labels) == jsonencode({ mac = ["jumpstart-pc"] }) && !strcontains(output.runners.onprem.machines.mac.run, "--local-network")
    error_message = "A machine only runs jobs for its pools' labels, and they can't reach its network unless the file says so."
  }
}

run "rejects_bad_runners_pc" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-runners-pc.yaml"
  }
  expect_failures = [output.client]
}

run "rejects_bad_runners" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-runners.yaml"
  }
  expect_failures = [output.client]
}

run "tunnel_services" {
  command = plan
  variables {
    config_file = "tests/fixtures/tunnels.yaml"
  }

  assert {
    condition     = output.apps.tunnels["office"].name == "test-office" && output.apps.tunnels["office"].replicas == 2
    error_message = "A tunnel is <prefix>-<name>, with its replicas."
  }
  assert {
    condition     = output.apps.tunnel_services["grafana"].host == "grafana.test.example" && output.apps.tunnel_services["grafana"].internal
    error_message = "A tunnel service is internal at <name>.<domain> by default."
  }
  assert {
    condition     = jsonencode(output.apps.tunnel_services["grafana"].access_groups) == jsonencode(["cf-shared-admin", "cf-shared-readonly", "team-ops"])
    error_message = "An internal app allows its Cloudflare roles and teams."
  }
  assert {
    condition     = length([for k in keys(output.apps.services) : k if endswith(k, "/grafana")]) == 0
    error_message = "Tunnel services are not ECS services."
  }
  assert {
    condition     = output.apps.tunnel_services["orchard"].origin == "https://controller.local:6120" && output.apps.tunnel_services["orchard"].origin_server_name == "orchard-controller"
    error_message = "With on-prem runners, the Orchard controller is published from its LAN address, checked against its own certificate."
  }
  assert {
    condition     = output.apps.tunnel_services["orchard"].ca_pool == "/etc/cloudflared/ca/orchard.crt" && jsonencode(output.apps.tunnel_services["orchard"].access_groups) == jsonencode(["team-ops", "team-admin"])
    error_message = "Orchard is internal, for the ops and admin teams."
  }
  assert {
    condition     = keys(output.cloudflare.team_groups) == ["team-admin", "team-ops"]
    error_message = "Only the teams a tunnel app allows get an Access group."
  }
  assert {
    condition     = length(output.cloudflare.rate_limits) == 1 && output.cloudflare.rate_limits[0].requests == 50 && output.cloudflare.rate_limits[0].period == 10
    error_message = "A Free zone gets one zone-wide rate limit, the tightest of its external apps."
  }
  assert {
    condition     = strcontains(output.cloudflare.rate_limits[0].expression, "http.request.uri.path") && !output.cloudflare.managed_waf
    error_message = "Free rules match on the path only, and the paid managed ruleset stays off."
  }
  assert {
    condition     = output.apps.tunnel_services["status"].rate_limit == null ? false : output.apps.tunnel_services["status"].rate_limit.timeout == 10
    error_message = "An external app's rate limit takes the golden-path defaults."
  }
  assert {
    condition     = output.apps.tunnel_alert_emails == ["team-ops@test.example", "team-admin@test.example"]
    error_message = "Tunnel health alerts go to the ops and admin teams."
  }
}

run "tunnel_rate_limits_pro" {
  command = plan
  variables {
    config_file = "tests/fixtures/tunnels-pro.yaml"
  }

  assert {
    condition     = [for r in output.cloudflare.rate_limits : r.ref] == ["jumpstart-tunnel-api", "jumpstart-tunnel-shared"]
    error_message = "Pro has two rules: the first app gets its own, the rest share the last."
  }
  assert {
    condition     = output.cloudflare.rate_limits[0].expression == "(http.host eq \"api.test.example\")" && output.cloudflare.rate_limits[0].period == 60
    error_message = "Paid plans match each app by host, with its own period."
  }
  assert {
    condition     = output.cloudflare.rate_limits[1].requests == 30 && strcontains(output.cloudflare.rate_limits[1].expression, "\"cms.test.example\"")
    error_message = "A shared rule covers every remaining host with the tightest limit among them."
  }
  assert {
    condition     = output.cloudflare.managed_waf && !contains(keys(output.apps.tunnel_services), "orchard")
    error_message = "Pro runs the managed ruleset; no runners means no Orchard app."
  }
}

run "bad_tunnels" {
  command = plan
  variables {
    config_file = "tests/fixtures/bad-tunnels.yaml"
  }
  expect_failures = [output.client]
}

run "auto_release" {
  command = plan
  variables {
    config_file = "tests/fixtures/auto-release.yaml"
  }

  assert {
    condition     = jsonencode(keys(output.github.repos["workflows"].environments)) == jsonencode(["release"]) && jsonencode([output.github.repos["workflows"].environments["release"].branches, output.github.repos["workflows"].environments["release"].tags]) == jsonencode([["main"], []])
    error_message = "A repo with auto_release gets the release environment, from main only."
  }
  assert {
    condition     = length(output.github.repos["docs"].environments) == 0
    error_message = "A repo without auto_release gets no release environment."
  }
  assert {
    condition     = output.github.repos["workflows"].tag_creation == "apps" && output.github.repos["docs"].tag_creation == "apps" && jsonencode(output.github.repos["workflows"].tag_app_ids) == "[12345]" && length(output.github.repos["docs"].tag_app_ids) == 0
    error_message = "With release_app_id set, only the release app creates or moves v* tags, and only in the repo it is installed on."
  }
}

# ---- SOC 2 and security services ---------------------------------------------

run "soc2_readiness_by_default" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = output.compliance.soc2.mode == "readiness" && output.compliance.soc2.can_enforce
    error_message = "SOC 2 starts in readiness, and a growth client could enforce it."
  }
  assert {
    condition     = length(output.compliance.soc2.checks) > 0 && alltrue([for c in output.compliance.soc2.checks : length(c.criteria) > 0 && c.fix != ""])
    error_message = "Every check names the criteria it backs and how to fix it."
  }
  assert {
    condition     = length(output.compliance.soc2.people) > 0 && alltrue([for p in output.compliance.soc2.people : length(p.criteria) > 0 && p.ask != ""])
    error_message = "The controls that need a person each name their criteria and what the auditor asks for."
  }
  assert {
    condition     = !output.github.soc2_enforced
    error_message = "Readiness doesn't make the github stack fail on 2FA."
  }
  assert {
    condition     = output.security.admin_account == "security-audit" && join(",", output.security.guardduty.regions) == "us-west-2"
    error_message = "GuardDuty runs from security-audit in every allowed region."
  }
  assert {
    condition     = length(output.security.guardduty.features) == 6 && !anytrue(values(output.security.guardduty.features))
    error_message = "Every protection plan is set, and all are off by default."
  }
  assert {
    condition     = output.compliance.soc2.evidence == null && output.logs.evidence == null && contains(output.compliance.soc2.gaps, "evidence_locker")
    error_message = "Readiness leaves the evidence locker off, and reports it as a gap."
  }
  assert {
    condition     = !contains(keys(output.github.repos["app"].account_variables), "AWS_EVIDENCE_ACCOUNT_ID")
    error_message = "With the locker off, the ci repo gets no evidence account variable."
  }
  assert {
    condition     = jsonencode(output.compliance.soc2.access_review) == jsonencode({ folder = "access-reviews", reviewers = ["admin"] })
    error_message = "The admin team signs off the quarterly access review by default."
  }
}

run "rejects_unknown_access_reviewers" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-bad-reviewers.yaml"
  }
  expect_failures = [output.compliance]
}

run "soc2_categories_off_by_default" {
  command = plan
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }

  assert {
    condition     = jsonencode(output.compliance.soc2.categories) == jsonencode(["security"]) && alltrue([for c in output.compliance.soc2.checks : c.category == "security"])
    error_message = "Security is the only category until the client turns another on."
  }
  assert {
    condition     = jsonencode([for p in output.compliance.soc2.people : p.criteria if p.id == "continuity"][0]) == jsonencode(["CC9.1"])
    error_message = "Without Availability, the continuity plan backs CC9.1 only."
  }
}

run "soc2_categories_report_their_gaps" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-categories-gaps.yaml"
  }

  assert {
    condition     = jsonencode(output.compliance.soc2.categories) == jsonencode(["security", "availability", "confidentiality"])
    error_message = "Availability and Confidentiality join Security once turned on."
  }
  assert {
    condition = alltrue([for id in ["capacity_alarms", "service_redundancy", "db_standby", "backup_copies", "restore_tests", "retention_bounded"] :
    contains(output.compliance.soc2.gaps, id)])
    error_message = "One task, a single-zone database, no backup plan, logs kept forever and no alarms or Health forwarded are each a gap."
  }
  assert {
    condition     = length([for c in output.compliance.soc2.checks : c if c.category == "availability" && alltrue([for k in c.criteria : startswith(k, "A1.")])]) == 5
    error_message = "Availability adds five checks, each backing A1 criteria."
  }
  assert {
    condition     = length(regexall("prod/api", [for c in output.compliance.soc2.checks : c.fix if c.id == "service_redundancy"][0])) == 1 && length(regexall("prod/main", [for c in output.compliance.soc2.checks : c.fix if c.id == "db_standby"][0])) == 1
    error_message = "The fixes name the protected service and database that fall short, and nothing in dev."
  }
  assert {
    condition     = alltrue([for id in ["availability_commitments", "data_inventory", "confidentiality_agreements", "disposal"] : contains([for p in output.compliance.soc2.people : p.id], id)])
    error_message = "Each category adds the controls that need a person."
  }
  assert {
    condition     = contains([for p in output.compliance.soc2.people : p.criteria if p.id == "continuity"][0], "A1.3")
    error_message = "With Availability, the continuity plan's test backs A1.3 too."
  }
}

run "soc2_categories_enforced" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-categories-enforced.yaml"
  }

  assert {
    condition     = output.compliance.soc2.ready && length(output.compliance.soc2.gaps) == 0 && length(output.compliance.soc2.checks) == 23
    error_message = "Two tasks, a standby, copied and restore-tested backups and alarms with Health forwarded meet all 23 checks: 12 floor, 5 application, 5 availability, 1 confidentiality."
  }
}

run "rejects_categories_with_soc2_off" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-categories-off.yaml"
  }
  expect_failures = [output.compliance]
}

run "soc2_application_checks" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-app-unscanned.yaml"
  }

  assert {
    condition = jsonencode(sort([for c in output.compliance.soc2.checks : c.id if c.scope == "application"])) == jsonencode(
    ["app_db_encryption", "app_db_private", "app_image_scan", "app_secret_scan", "app_service_boundary"])
    error_message = "A client with services and a database gets the application checks."
  }
  assert {
    condition     = alltrue([for c in output.compliance.soc2.checks : c.pass if c.built_in]) && length([for c in output.compliance.soc2.checks : c if c.built_in && c.scope != "application"]) == 0
    error_message = "Built-in checks are the application's, and always hold."
  }
  assert {
    condition     = contains(output.compliance.soc2.gaps, "app_secret_scan") && length(regexall("for web,", [for c in output.compliance.soc2.checks : c.fix if c.id == "app_secret_scan"][0])) == 1
    error_message = "The service repo without the secret scan is a gap, named in the fix; the infra repo, which requires it, isn't."
  }
  assert {
    condition     = alltrue([for id in ["app_sign_in", "app_access_control", "app_audit_log", "pentest"] : contains([for p in output.compliance.soc2.people : p.id if p.scope == "application"], id)])
    error_message = "The application's own code controls are under people, scoped to the application."
  }
}

run "soc2_no_application_checks_without_workloads" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-no-app.yaml"
  }

  assert {
    condition     = length([for c in output.compliance.soc2.checks : c if c.scope == "application"]) == 0 && length(output.compliance.soc2.checks) == 12
    error_message = "With no services, databases or sites, no application check is shown, so nothing passes for free."
  }
}

run "soc2_readiness_at_free" {
  command = plan
  variables {
    config_file = "tests/fixtures/free.yaml"
  }

  assert {
    condition     = output.compliance.soc2.mode == "readiness" && !output.compliance.soc2.can_enforce && !output.compliance.soc2.ready
    error_message = "Readiness works at free, which can't enforce."
  }
  assert {
    condition     = contains(output.compliance.soc2.gaps, "org_trail") && contains(output.compliance.soc2.gaps, "guardduty")
    error_message = "At free, readiness reports the org trail and GuardDuty as gaps without failing the plan."
  }
  assert {
    condition     = output.security.guardduty == null
    error_message = "Free has no GuardDuty."
  }
}

run "soc2_enforced" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-enforced.yaml"
  }

  assert {
    condition     = output.compliance.soc2.ready && length(output.compliance.soc2.gaps) == 0
    error_message = "A startup client with monitoring forwarding GuardDuty meets the floor."
  }
  assert {
    condition     = output.github.soc2_enforced
    error_message = "Enforced, the github stack checks the org's live 2FA setting."
  }
  assert {
    condition     = join(",", output.security.guardduty.regions) == "eu-west-1,us-west-2"
    error_message = "GuardDuty covers every allowed region."
  }
  assert {
    condition     = output.security.guardduty.features["S3_DATA_EVENTS"] && output.security.guardduty.features["RDS_LOGIN_EVENTS"] && !output.security.guardduty.features["EBS_MALWARE_PROTECTION"]
    error_message = "Only the named protection plans are on."
  }
  assert {
    condition     = output.logs.evidence.retention_days == 400 && output.logs.evidence.lock_mode == "GOVERNANCE" && output.logs.evidence.role == "aws-security-evidence-role" && output.logs.evidence.reader_role == "aws-security-evidence-reader-role"
    error_message = "Enforced turns the evidence locker on: 400 days, locked like the log archive."
  }
  assert {
    condition     = jsonencode(sort(output.logs.evidence.subjects)) == jsonencode(["repo:test/infra:environment:infra", "repo:test/infra:ref:refs/heads/main"])
    error_message = "On GitHub Team the writer role trusts the nightly job on main or in the infra environment, nothing else."
  }
  assert {
    condition     = output.github.repos["infra"].account_variables["AWS_EVIDENCE_ACCOUNT_ID"] == "security-audit" && output.compliance.soc2.evidence.bucket_format == "aws-security-evidence-logs-%s-s3"
    error_message = "The nightly job finds the locker from the ci repo's AWS_EVIDENCE_ACCOUNT_ID and the bucket format."
  }
}

run "soc2_evidence_locker_before_enforcing" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-evidence-early.yaml"
  }

  assert {
    condition     = output.compliance.soc2.mode == "readiness" && output.compliance.soc2.evidence.account == "security-audit" && !contains(output.compliance.soc2.gaps, "evidence_locker")
    error_message = "Readiness, even at free, can start the evidence locker early."
  }
  assert {
    condition     = jsonencode(output.logs.evidence.subjects) == jsonencode(["repo:test/infra:ref:refs/heads/main"])
    error_message = "On GitHub Free the writer role trusts main only."
  }
}

run "rejects_evidence_locker_off_while_enforced" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-evidence-off-enforced.yaml"
  }
  expect_failures = [output.compliance]
}

run "rejects_short_evidence_retention" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-evidence-short.yaml"
  }
  expect_failures = [output.compliance]
}

run "rejects_soc2_enforced_with_gaps" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-enforced-gaps.yaml"
  }
  expect_failures = [output.compliance]
}

run "soc2_grade_only_reports_enforced_gaps" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-enforced-gaps.yaml"
    grade_only  = true
  }

  assert {
    condition     = output.compliance.soc2.mode == "enforced" && contains(output.compliance.soc2.gaps, "log_retention") && contains(output.compliance.soc2.gaps, "findings_routed")
    error_message = "With grade_only, the nightly report sees an enforced config's gaps instead of a failed plan."
  }
}

run "rejects_soc2_enforced_at_free" {
  command = plan
  variables {
    config_file = "tests/fixtures/soc2-enforced-free.yaml"
  }
  expect_failures = [output.compliance]
}

run "rejects_unknown_guardduty_plan" {
  command = plan
  variables {
    config_file = "tests/fixtures/guardduty-bad-plan.yaml"
  }
  expect_failures = [output.client]
}

# ---- SIEM (docs/siem.md) -----------------------------------------------------------

run "siem_is_off_at_every_scale" {
  command = plan
  variables {
    config_file = "tests/fixtures/enterprise.yaml"
  }

  assert {
    condition     = output.logs.siem == null && !output.scale.features.security.siem
    error_message = "The SIEM is an add-on: no scale turns it on."
  }
}

run "siem_on" {
  command = plan
  variables {
    config_file = "tests/fixtures/siem.yaml"
  }

  assert {
    condition = (
      output.ci.github_access.siem_role == output.logs.siem.collector_role
      && jsonencode(output.logs.siem.github_access) == jsonencode({ functions = { read_security = "aws-mgmt-github-access-read-security-fn", set_webhook = "aws-mgmt-github-access-set-webhook-fn" }, role = "aws-mgmt-github-access-siem-role" })
    )
    error_message = "The SIEM and the GitHub access app name the same role and functions."
  }
  assert {
    condition     = output.logs.account == "security-audit" && output.logs.siem.table == "aws-security-siem-activity-ddb"
    error_message = "The SIEM sits with the log archive."
  }
  assert {
    condition     = join(",", sort(keys(output.monitoring.forward))) == "alarms,guardduty,health,siem" && output.monitoring.forward["siem"].source == output.logs.siem.event.source
    error_message = "Its alerts go to Jumpstart's bus with the rest."
  }
  assert {
    condition     = output.logs.siem.search.trusted_principal == "arn:aws:iam::999999999999:role/aws-security-monitoring-console-role" && output.logs.siem.search.external_id == "jumpstart-test-0001"
    error_message = "Only the app's own role may search, never the reader role that staff can use."
  }
  assert {
    condition     = join(",", output.logs.siem.expected.searchers) == "kim@test.example,lee@test.example" && !output.logs.siem.expected.staff_search
    error_message = "Searchers are the active members of siem.searchers; Jumpstart's staff only if the client says so."
  }
  assert {
    condition     = join(",", output.logs.siem.expected.github.owners) == "lee-one" && join(",", output.logs.siem.expected.github.trusted_apps) == "renovate" && join(",", output.logs.siem.expected.google.super_admins) == "lee@test.example"
    error_message = "The rules compare against the owners and super admins this config gives."
  }
  assert {
    condition     = output.logs.siem.expected.people["ana@test.example"].github == "ana-three" && output.logs.siem.expected.people["old@test.example"].status == "suspended"
    error_message = "Person search knows everyone, including people who left."
  }
}

run "monitoring_without_siem_forwards_no_siem_events" {
  command = plan
  variables {
    config_file = "tests/fixtures/monitoring-regions.yaml"
  }

  assert {
    condition     = !contains(keys(output.monitoring.forward), "siem")
    error_message = "A client without the SIEM keeps its alert rule unchanged."
  }
}

run "rejects_siem_without_monitoring_or_with_unknown_settings" {
  command = plan
  variables {
    config_file = "tests/fixtures/siem-bad.yaml"
  }
  expect_failures = [output.logs]
}

run "rejects_siem_in_monitoring_forward" {
  command = plan
  variables {
    config_file = "tests/fixtures/siem-forward-bad.yaml"
  }
  expect_failures = [output.monitoring, output.monitoring_hub]
}

run "drift_alerts_go_to_admins_by_default" {
  command = plan
  variables {
    config_file = "tests/fixtures/self-managed.yaml"
  }

  assert {
    condition     = output.ci.drift.unmanaged && length(output.ci.drift.ignore) == 0
    error_message = "The nightly check looks for unmanaged resources and leaves nothing out by default."
  }
}

run "drift_settings_name_people_and_exceptions" {
  command = plan
  variables {
    config_file = "tests/fixtures/drift.yaml"
  }

  assert {
    condition     = join(",", output.ci.drift.notify) == "a-one,b-two"
    error_message = "The issue goes to active members of drift.notify who have a GitHub login."
  }
  assert {
    condition     = output.ci.drift.ignore[0].resource == "aws_s3_bucket/legacy-*" && length(output.ci.drift.ignore[0].attributes) == 0 && output.ci.drift.ignore[1].attributes[0] == "deployment_configs"
    error_message = "Each exception keeps its resource, reason and attributes."
  }
}

run "rejects_bad_drift_settings" {
  command = plan
  variables {
    config_file = "tests/fixtures/drift-bad.yaml"
  }
  expect_failures = [output.ci]
}

run "cloudflare_apps" {
  command = plan
  variables {
    config_file = "tests/fixtures/cloudflare-apps.yaml"
  }

  assert {
    condition     = join(",", sort(keys(output.apps.cloudflare_apps))) == "dev/board,dev/shop,dev/web,prod/shop,prod/web" && length(output.apps.services) == 0
    error_message = "A Cloudflare app runs in every environment unless envs says otherwise, and isn't an ECS service."
  }
  assert {
    condition     = output.apps.cloudflare_apps["prod/web"].worker == "cf-prod-web-worker" && output.apps.cloudflare_apps["prod/web"].database_name == "cf-prod-web-d1"
    error_message = "Names follow cf-<env>-<name>-<type>."
  }
  assert {
    condition     = output.apps.cloudflare_apps["prod/web"].host == "app.test.example" && output.apps.cloudflare_apps["dev/web"].host == "web.dev.test.example" && output.apps.cloudflare_apps["prod/shop"].host == "shop.test.example"
    error_message = "host is prod's address; the rest are at <name>.<env>.<domain>."
  }
  assert {
    condition     = output.apps.cloudflare_apps["prod/web"].access == null && length(output.apps.cloudflare_apps["dev/web"].access.allow) == 3
    error_message = "By default prod is public, and dev needs a sign-in from any Cloudflare role."
  }
  assert {
    condition     = output.apps.cloudflare_apps["dev/shop"].access == null && jsonencode(output.apps.cloudflare_apps["prod/shop"].access.allow) == jsonencode(["team-ops"])
    error_message = "env_overrides changes who can open one environment."
  }
  assert {
    condition     = contains(keys(output.cloudflare.team_groups), "team-ops")
    error_message = "A team an app lets in gets an Access group."
  }
  assert {
    condition     = output.apps.cloudflare_apps["dev/web"].database && !output.apps.cloudflare_apps["dev/shop"].database && output.apps.cloudflare_apps["dev/board"].jurisdiction == "eu"
    error_message = "An app has a D1 database unless it says no, in the jurisdiction it names."
  }
  assert {
    condition     = output.github.repos["shop"].environments["dev"].variables["CLOUDFLARE_ACCOUNT_ID"] == "abc123" && jsonencode(output.github.repos["shop"].environments["prod"].tags) == jsonencode(["v*"]) && contains(output.github.repos["shop"].required_checks, "shop ready")
    error_message = "The app's repo gets its GitHub environments, the Cloudflare account and the required check."
  }
  assert {
    condition     = contains(keys(output.github.repos["shop"].environments), "release")
    error_message = "A repo with a Cloudflare app in prod makes releases."
  }
}

run "cloudflare_apps_public_without_sign_in" {
  command = plan
  variables {
    config_file = "tests/fixtures/cloudflare-apps-free.yaml"
  }

  assert {
    condition     = output.apps.cloudflare_apps["dev/web"].access == null
    error_message = "Without a Google sign-in there is nothing to sign in with, so dev is public too."
  }
  assert {
    condition     = length(output.github.repos["infra"].environments) == 0
    error_message = "GitHub Free has no environments on private repos."
  }
}

run "rejects_bad_cloudflare_apps" {
  command = plan
  variables {
    config_file = "tests/fixtures/cloudflare-apps-bad.yaml"
  }
  expect_failures = [output.client]
}

run "service_behind_access" {
  command = plan
  variables {
    config_file = "tests/fixtures/service-hosts.yaml"
  }

  assert {
    condition     = output.apps.services["prod/admin"].host == "admin.test.example" && output.network.transit_gateway_id == null
    error_message = "An Access app may put a sign-in in front of a prod service."
  }
}

run "rejects_bad_service_hosts" {
  command = plan
  variables {
    config_file = "tests/fixtures/service-hosts-bad.yaml"
  }
  expect_failures = [output.client]
}
