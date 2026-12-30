# Who may change what a service's registry holds, with AWS mocked. Run from
# modules/aws-ecs-service:  terraform test

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111111111111:targetgroup/mock/0123456789abcdef" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock-role" }
  }
}

override_resource {
  target = aws_iam_role.deploy
  values = { arn = "arn:aws:iam::111111111111:role/aws-dev-api-deploy-role" }
}

variables {
  platform = {
    cluster_arn           = "arn:aws:ecs:us-west-2:111111111111:cluster/mock"
    cluster_name          = "mock"
    https_listener_arn    = "arn:aws:elasticloadbalancing:us-west-2:111111111111:listener/app/mock/0123456789abcdef/0123456789abcdef"
    alb_security_group_id = "sg-0123456789abcdef0"
    alb_arn_suffix        = "app/mock/0123456789abcdef"
    public_tasks          = true
    alerts_topic_arn      = "arn:aws:sns:us-west-2:111111111111:mock"
  }
  network                  = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-0123456789abcdef0"] }
  listener_priority        = 100
  github_oidc_provider_arn = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com"
  boundary_policy_arn      = "arn:aws:iam::111111111111:policy/mock"
}

run "config" {
  module {
    source = "../config"
  }
  variables {
    config_file = "../../examples/acme/jumpstart.yaml"
  }
}

run "only_deploys_add_images" {
  command = apply
  variables {
    service  = merge(run.config.apps.services["dev/api"], { database = null, cache = null })
    platform = merge(var.platform, { deploy_infra_role_arn = "arn:aws:iam::111111111111:role/mock" })
  }

  assert {
    condition = one([
      for s in jsondecode(aws_ecr_repository_policy.this.policy).Statement : s.Condition.ArnNotEquals["aws:PrincipalArn"] if s.Effect == "Deny" && contains(flatten([s.Action]), "ecr:PutImage")
    ]) == "arn:aws:iam::111111111111:role/aws-dev-api-deploy-role"
    error_message = "Only the service's deploy role adds images."
  }
  assert {
    condition = one([
      for s in jsondecode(aws_ecr_repository_policy.this.policy).Statement : contains(s.Condition.ArnNotLike["aws:PrincipalArn"], "arn:aws:iam::111111111111:role/aws-*-terraform-apply-role") if s.Effect == "Deny" && contains(flatten([s.Action]), "ecr:SetRepositoryPolicy")
    ])
    error_message = "Terraform keeps managing the registry, and others can't."
  }
}

run "friendly_admins_manage_the_registry" {
  command = apply
  variables {
    service  = merge(run.config.apps.services["dev/api"], { database = null, cache = null, admin_permission_set = "Dev-Admin" })
    platform = merge(var.platform, { deploy_infra_role_arn = "arn:aws:iam::111111111111:role/mock" })
  }

  assert {
    condition = one([
      for s in jsondecode(aws_ecr_repository_policy.this.policy).Statement : contains(s.Condition.ArnNotLike["aws:PrincipalArn"], "arn:aws:iam::111111111111:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_Dev-Admin_*") if s.Effect == "Deny" && contains(flatten([s.Action]), "ecr:SetRepositoryPolicy")
    ])
    error_message = "The environment's admins manage the registry under their friendly name too."
  }
}
