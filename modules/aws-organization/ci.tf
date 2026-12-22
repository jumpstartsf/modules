# ---- Member-account CI roles --------------------------------------------------
# Lets GitHub Actions sign in to every member account with OIDC, with no stored
# keys. Each account gets two roles, named by its scope:
#   aws-<scope>-terraform-plan-role   read-only, for pull requests and main
#   aws-<scope>-terraform-apply-role  admin, for the infra environment only, or
#                                     a release environment's own (infra-prod)
# Accounts added later get them automatically.

locals {
  ci_stacksets = try(var.ci.stacksets, {})
  github_oidc  = "token.actions.githubusercontent.com"

  # What each role trusts, per scope.
  ci_trust = { for key, subjects in merge(
    { for scope, s in local.ci_stacksets : "${scope}/plan" => try(var.ci.plan_subjects, []) },
    { for scope, s in local.ci_stacksets : "${scope}/apply" => try(s.apply_subjects, var.ci.apply_subjects, []) },
    ) : key => {
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = { Ref = "GitHubOidc" } }
      Condition = {
        StringEquals = { "${local.github_oidc}:aud" = "sts.amazonaws.com" }
        # Like, not Equals: release subjects end in a pattern (refs/tags/v*).
        StringLike = { "${local.github_oidc}:sub" = subjects }
      }
    }]
  } }

  ci_templates = { for scope, s in local.ci_stacksets : scope => {
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Jumpstart CI: GitHub OIDC provider and Terraform roles for ${scope} accounts"
    Resources = {
      # Thumbprints are optional: IAM trusts GitHub's certificate authority.
      GitHubOidc = {
        Type = "AWS::IAM::OIDCProvider"
        Properties = {
          Url          = "https://${local.github_oidc}"
          ClientIdList = ["sts.amazonaws.com"]
        }
      }
      PlanRole = {
        Type = "AWS::IAM::Role"
        Properties = {
          RoleName                 = s.plan_role
          Description              = "Terraform plan from GitHub Actions: read-only. Managed by Jumpstart; do not edit."
          AssumeRolePolicyDocument = local.ci_trust["${scope}/plan"]
          ManagedPolicyArns        = ["arn:aws:iam::aws:policy/ReadOnlyAccess"]
          # Reads that ReadOnlyAccess leaves out.
          Policies = [{
            PolicyName = "read-gaps"
            PolicyDocument = {
              Version   = "2012-10-17"
              Statement = [{ Effect = "Allow", Action = ["oam:ListTagsForResource"], Resource = "*" }]
            }
          }]
          MaxSessionDuration = 3600
        }
      }
      ApplyRole = {
        Type = "AWS::IAM::Role"
        Properties = {
          RoleName                 = s.apply_role
          Description              = "Terraform apply from GitHub Actions, from its infra environment only. Managed by Jumpstart; do not edit."
          AssumeRolePolicyDocument = local.ci_trust["${scope}/apply"]
          ManagedPolicyArns        = ["arn:aws:iam::aws:policy/AdministratorAccess"]
          # A long apply renews its session.
          MaxSessionDuration = 7200
        }
      }
    }
    Outputs = {
      GitHubOidcArn = { Value = { Ref = "GitHubOidc" } }
    }
  } }
}

resource "aws_cloudformation_stack_set" "ci" {
  for_each         = local.ci_stacksets
  name             = each.value.name
  description      = "Jumpstart CI roles for ${each.key} accounts."
  permission_model = "SERVICE_MANAGED"
  capabilities     = ["CAPABILITY_NAMED_IAM"]
  template_body    = jsonencode(local.ci_templates[each.key])
  tags             = var.tags

  auto_deployment {
    enabled                          = true
    retain_stacks_on_account_removal = false
  }

  lifecycle {
    ignore_changes = [administration_role_arn]
  }

  depends_on = [aws_organizations_organization.this]
}

resource "aws_cloudformation_stack_set_instance" "ci" {
  for_each                  = local.ci_stacksets
  stack_set_name            = aws_cloudformation_stack_set.ci[each.key].name
  stack_set_instance_region = var.aws.primary_region

  deployment_targets {
    organizational_unit_ids = [for ou in each.value.ous : local.ou_ids[ou]]
  }
}
