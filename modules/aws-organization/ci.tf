# ---- Member-account CI roles --------------------------------------------------
# Lets GitHub Actions sign in to every member account with OIDC, with no stored
# keys. Each account gets two roles, named by its scope:
#   aws-<scope>-terraform-plan-role   reads settings but no data, for pull
#                                     requests and main, and only from
#                                     ci.plan_workflows
#   aws-<scope>-terraform-apply-role  admin, for the infra environment only, or
#                                     a release environment's own (infra-prod),
#                                     and with strict only from
#                                     ci.apply_workflows
# Accounts added later get them automatically. An account the client already had
# gets the same roles from a StackSet of its own (adopted.tf).

locals {
  ci_stacksets = try(var.ci.stacksets, {})
  ci_adopted   = try(var.ci.adopted, {})
  ci_scopes = merge(
    { for scope, s in local.ci_stacksets : scope => merge(s, { github_oidc = false }) },
    local.ci_adopted,
  )
  github_oidc = "token.actions.githubusercontent.com"

  # An account has one identity provider for GitHub: the template's own, or the
  # one that was there. Maps, so both have one type.
  oidc_ref = {
    ours     = tomap({ Ref = "GitHubOidc" })
    existing = tomap({ "Fn::Sub" = "arn:aws:iam::$${AWS::AccountId}:oidc-provider/${local.github_oidc}" })
  }

  # What each role trusts, per scope.
  ci_trust = { for key, subjects in merge(
    { for scope, s in local.ci_scopes : "${scope}/plan" => try(var.ci.plan_subjects, []) },
    { for scope, s in local.ci_scopes : "${scope}/apply" => try(s.apply_subjects, var.ci.apply_subjects, []) },
    ) : key => {
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = local.ci_scopes[split("/", key)[0]].github_oidc ? local.oidc_ref.existing : local.oidc_ref.ours }
      Condition = {
        StringEquals = { "${local.github_oidc}:aud" = "sts.amazonaws.com" }
        # Like, not Equals: release subjects end in a pattern (refs/tags/v*).
        # A role also names the workflows it trusts, whichever run calls them: a
        # pull request can change its own workflow files, and other jobs run in
        # the infra environment. The apply roles do once strict is on.
        StringLike = merge(
          { "${local.github_oidc}:sub" = subjects },
          { for workflows in [endswith(key, "/plan") ? var.ci.plan_workflows : var.ci.apply_workflows] : "${local.github_oidc}:job_workflow_ref" => workflows if length(workflows) > 0 },
        )
      }
    }]
  } }

  # A plan reads settings, not the data in an account.
  plan_buckets = [for b in try(var.ci.plan_buckets, []) : "arn:aws:s3:::${b}/*"]
  plan_denies = concat(try(var.ci.plan_denies, []), [merge(
    { Sid = "NoFiles", Effect = "Deny", Action = ["s3:GetObject", "s3:GetObjectVersion"] },
    { for k in ["Resource"] : k => "*" if length(local.plan_buckets) == 0 },
    { for k in ["NotResource"] : k => local.plan_buckets if length(local.plan_buckets) > 0 },
  )])

  ci_templates = { for scope, s in local.ci_scopes : scope => {
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Jumpstart CI: GitHub OIDC provider and Terraform roles for ${scope} accounts"
    Resources = { for name, r in {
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
          Policies = [
            {
              # Reads that ReadOnlyAccess leaves out.
              PolicyName = "read-gaps"
              PolicyDocument = {
                Version   = "2012-10-17"
                Statement = [{ Effect = "Allow", Action = ["oam:ListTagsForResource"], Resource = "*" }]
              }
            },
            {
              PolicyName     = "no-data"
              PolicyDocument = { Version = "2012-10-17", Statement = local.plan_denies }
            },
          ]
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
    } : name => r if name != "GitHubOidc" || !s.github_oidc }
    Outputs = {
      GitHubOidcArn = { Value = s.github_oidc ? local.oidc_ref.existing : local.oidc_ref.ours }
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
