locals {
  # Global services, which the region limit must not cover.
  global_service_actions = [
    "a4b:*", "account:*", "acm:*", "aws-marketplace:*", "aws-portal:*", "budgets:*",
    "ce:*", "chime:*", "cloudfront:*", "config:*", "cur:*", "directconnect:*",
    "ec2:DescribeRegions", "ec2:DescribeTransitGateways", "ec2:DescribeVpnGateways",
    "fms:*", "globalaccelerator:*", "health:*", "iam:*", "importexport:*", "kms:*",
    "mobileanalytics:*", "networkmanager:*", "organizations:*", "pricing:*",
    "route53:*", "route53domains:*", "route53-recovery-cluster:*",
    "route53-recovery-control-config:*", "route53-recovery-readiness:*",
    "s3:GetAccountPublic*", "s3:ListAllMyBuckets", "s3:ListMultiRegionAccessPoints",
    "s3:PutAccountPublic*", "shield:*", "sso:*", "sso-directory:*", "identitystore:*",
    "sts:*", "support:*", "supportplans:*", "trustedadvisor:*", "waf:*",
    "waf-regional:*", "wafv2:*", "wellarchitected:*",
  ]

  baseline_scp = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "DenyLeavingOrg"
        Effect   = "Deny"
        Action   = ["organizations:LeaveOrganization"]
        Resource = "*"
      },
      {
        Sid       = "DenyRootUser"
        Effect    = "Deny"
        Action    = "*"
        Resource  = "*"
        Condition = { StringLike = { "aws:PrincipalArn" = "arn:aws:iam::*:root" } }
      },
      {
        Sid    = "DenyDisablingSecurityServices"
        Effect = "Deny"
        Action = [
          "access-analyzer:DeleteAnalyzer",
          "cloudtrail:DeleteTrail", "cloudtrail:PutEventSelectors", "cloudtrail:StopLogging", "cloudtrail:UpdateTrail",
          "config:DeleteConfigurationRecorder", "config:DeleteDeliveryChannel", "config:StopConfigurationRecorder",
          "guardduty:DeleteDetector", "guardduty:DisassociateFromAdministratorAccount", "guardduty:DisassociateFromMasterAccount", "guardduty:UpdateDetector",
          "securityhub:DisableSecurityHub", "securityhub:DisassociateFromAdministratorAccount",
        ]
        Resource  = "*"
        Condition = { ArnNotLike = { "aws:PrincipalArn" = local.ci_role_arn_pattern } }
      },
      {
        Sid       = "DenyOutsideAllowedRegions"
        Effect    = "Deny"
        NotAction = local.global_service_actions
        Resource  = "*"
        Condition = {
          StringNotEquals = { "aws:RequestedRegion" = var.aws.allowed_regions }
          ArnNotLike      = { "aws:PrincipalArn" = local.ci_role_arn_pattern }
        }
      },
      {
        Sid    = "ProtectJumpstartRoles"
        Effect = "Deny"
        Action = [
          # Nobody but CI may create a role with a CI role's name.
          "iam:AttachRolePolicy", "iam:CreateRole", "iam:DeleteRole", "iam:DeleteRolePermissionsBoundary", "iam:DeleteRolePolicy",
          "iam:DetachRolePolicy", "iam:PutRolePermissionsBoundary", "iam:PutRolePolicy", "iam:TagRole",
          "iam:UntagRole", "iam:UpdateAssumeRolePolicy", "iam:UpdateRole", "iam:UpdateRoleDescription",
        ]
        Resource = [
          local.ci_role_arn_pattern,
          "arn:aws:iam::*:role/${var.aws.jumpstart_role_pattern}",
          "arn:aws:iam::*:role/OrganizationAccountAccessRole",
          "arn:aws:iam::*:role/stacksets-exec-*",
        ]
        # StackSets creates the member accounts' CI roles.
        Condition = { ArnNotLike = { "aws:PrincipalArn" = [local.ci_role_arn_pattern, "arn:aws:iam::*:role/stacksets-exec-*"] } }
      },
      {
        # CI signs in through this provider.
        Sid    = "ProtectGitHubOidc"
        Effect = "Deny"
        Action = [
          "iam:AddClientIDToOpenIDConnectProvider", "iam:DeleteOpenIDConnectProvider",
          "iam:RemoveClientIDFromOpenIDConnectProvider", "iam:UpdateOpenIDConnectProviderThumbprint",
        ]
        Resource  = "arn:aws:iam::*:oidc-provider/token.actions.githubusercontent.com"
        Condition = { ArnNotLike = { "aws:PrincipalArn" = [local.ci_role_arn_pattern, "arn:aws:iam::*:role/stacksets-exec-*"] } }
      },
      {
        # Nobody deletes the logs, and only CI changes their buckets.
        Sid    = "ProtectLogObjects"
        Effect = "Deny"
        Action = [
          "s3:BypassGovernanceRetention", "s3:DeleteObject", "s3:DeleteObjectVersion",
          "s3:PutObjectLegalHold", "s3:PutObjectRetention",
        ]
        Resource = "arn:aws:s3:::${var.aws.log_bucket_pattern}/*"
      },
      {
        Sid    = "ProtectLogBuckets"
        Effect = "Deny"
        Action = [
          "s3:DeleteBucket", "s3:DeleteBucketPolicy", "s3:PutBucketObjectLockConfiguration", "s3:PutBucketPolicy",
          "s3:PutBucketVersioning", "s3:PutEncryptionConfiguration", "s3:PutLifecycleConfiguration",
        ]
        Resource  = "arn:aws:s3:::${var.aws.log_bucket_pattern}"
        Condition = { ArnNotLike = { "aws:PrincipalArn" = local.ci_role_arn_pattern } }
      },
      {
        Sid    = "ProtectBoundaryPolicy"
        Effect = "Deny"
        Action = [
          "iam:CreatePolicyVersion", "iam:DeletePolicy", "iam:DeletePolicyVersion", "iam:SetDefaultPolicyVersion",
        ]
        Resource = "arn:aws:iam::*:policy/${var.aws.boundary_policy}"
        Condition = {
          ArnNotLike = { "aws:PrincipalArn" = ["arn:aws:iam::*:role/stacksets-exec-*", local.ci_role_arn_pattern] }
        }
      },
    ]
  }

  # Protected environments: no IAM users or keys, and only the environment's
  # own readonly, data and break-glass admin permission sets may act there.
  protected_scp = { for env, path in local.protected_ou_paths : env => {
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "DenyIamUsersAndKeys"
        Effect   = "Deny"
        Action   = ["iam:CreateAccessKey", "iam:CreateLoginProfile", "iam:CreateUser", "iam:UpdateLoginProfile"]
        Resource = "*"
      },
      {
        Sid      = "OnlyThisEnvsPermissionSets"
        Effect   = "Deny"
        Action   = "*"
        Resource = "*"
        Condition = {
          ArnLike = { "aws:PrincipalArn" = "arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/*" }
          # Under both names while aws.friendly_sign_in changes, so the switch
          # locks nobody out.
          ArnNotLike = { "aws:PrincipalArn" = [
            for name in distinct(concat(
              [for role in ["readonly", "data", "admin"] : "aws-${env}-${role}-ps"],
              [for name, ps in var.aws.permission_sets : name if ps.scope == env && contains(["readonly", "data", "admin"], ps.role)],
            )) : "arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_${name}_*"
          ] }
        }
      },
    ]
  } }

  # Accounts in the Suspended OU can do nothing. Move an account there before
  # closing it, or while investigating it.
  suspended_scp = {
    Version   = "2012-10-17"
    Statement = [{ Sid = "DenyEverything", Effect = "Deny", Action = "*", Resource = "*" }]
  }

  # Data perimeter: S3, SQS, KMS, Secrets Manager and STS answer only the
  # organization and AWS services, over TLS. To let a vendor in, tag the
  # resource jumpstart:external-access=true. Sign-in through GitHub and
  # Identity Center still works.
  perimeter_services = ["s3:*", "sqs:*", "kms:*", "secretsmanager:*"]
  data_perimeter_rcp = {
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "OnlyOrgIdentities"
        Effect    = "Deny"
        Principal = "*"
        Action = concat(local.perimeter_services, [
          "sts:AssumeRole", "sts:DecodeAuthorizationMessage", "sts:GetAccessKeyInfo", "sts:GetFederationToken",
          "sts:GetServiceBearerToken", "sts:GetSessionToken", "sts:SetContext",
        ])
        Resource = "*"
        Condition = {
          StringNotEqualsIfExists = {
            "aws:PrincipalOrgID"                        = aws_organizations_organization.this.id
            "aws:ResourceTag/jumpstart:external-access" = "true"
          }
          BoolIfExists = { "aws:PrincipalIsAWSService" = "false" }
        }
      },
      {
        Sid       = "ServicesOnlyForTheOrg"
        Effect    = "Deny"
        Principal = "*"
        Action    = concat(local.perimeter_services, ["sts:*"])
        Resource  = "*"
        Condition = {
          StringNotEqualsIfExists = {
            "aws:SourceOrgID"                           = aws_organizations_organization.this.id
            "aws:ResourceTag/jumpstart:external-access" = "true"
          }
          Null = { "aws:SourceAccount" = "false" }
          Bool = { "aws:PrincipalIsAWSService" = "true" }
        }
      },
      {
        Sid       = "OnlyTls"
        Effect    = "Deny"
        Principal = "*"
        Action    = concat(local.perimeter_services, ["sts:*"])
        Resource  = "*"
        Condition = { BoolIfExists = { "aws:SecureTransport" = "false" } }
      },
    ]
  }

  # Allows everything except the guardrails, so nothing created under it can
  # get around them.
  boundary_document = {
    Version = "2012-10-17"
    Statement = [
      { Sid = "AllowAll", Effect = "Allow", Action = "*", Resource = "*" },
      {
        Sid      = "DenyIamUsersAndKeys"
        Effect   = "Deny"
        Action   = ["iam:CreateAccessKey", "iam:CreateLoginProfile", "iam:CreateUser"]
        Resource = "*"
      },
      {
        Sid      = "NewRolesMustCarryTheBoundary"
        Effect   = "Deny"
        Action   = ["iam:CreateRole", "iam:PutRolePermissionsBoundary"]
        Resource = "*"
        Condition = { StringNotEquals = { "iam:PermissionsBoundary" = {
          "Fn::Sub" = "arn:aws:iam::$${AWS::AccountId}:policy/${var.aws.boundary_policy}"
        } } }
      },
      {
        Sid      = "DenyRemovingBoundaries"
        Effect   = "Deny"
        Action   = ["iam:DeleteRolePermissionsBoundary", "iam:DeleteUserPermissionsBoundary"]
        Resource = "*"
      },
      {
        Sid      = "DenyEditingTheBoundary"
        Effect   = "Deny"
        Action   = ["iam:CreatePolicyVersion", "iam:DeletePolicy", "iam:DeletePolicyVersion", "iam:SetDefaultPolicyVersion"]
        Resource = { "Fn::Sub" = "arn:aws:iam::$${AWS::AccountId}:policy/${var.aws.boundary_policy}" }
      },
      {
        Sid      = "DenyOrgAndAccountChanges"
        Effect   = "Deny"
        Action   = ["account:Close*", "account:Put*", "account:Delete*", "organizations:*"]
        Resource = "*"
      },
    ]
  }

  boundary_template = {
    AWSTemplateFormatVersion = "2010-09-09"
    Description              = "Jumpstart workload permissions boundary"
    Resources = {
      Boundary = {
        Type = "AWS::IAM::ManagedPolicy"
        Properties = {
          ManagedPolicyName = var.aws.boundary_policy
          Description       = "Jumpstart permissions boundary. Managed by Terraform via StackSet; do not edit."
          PolicyDocument    = local.boundary_document
        }
      }
    }
  }
}
