# A mocked AWS account, shared by the test files in this folder.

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
