locals {
  # Global services answer from us-east-1 whatever the client's regions are,
  # so the region guardrail must not cover them.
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
          # CreateRole too: the SCPs exempt roles by name, so nobody else may
          # create a role with a CI role's name.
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
        # StackSets creates the member-account CI roles.
        Condition = { ArnNotLike = { "aws:PrincipalArn" = [local.ci_role_arn_pattern, "arn:aws:iam::*:role/stacksets-exec-*"] } }
      },
      {
        # Every CI and deploy role trusts this provider; removing it stops CI.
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
        # Org logs: nobody deletes them, and only CI changes the buckets'
        # settings. Services that write logs aren't subject to SCPs, and S3
        # lifecycle expiry still runs.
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

  # Protected environments: no IAM users or keys, and only the env's own
  # readonly and break-glass admin permission sets may act there. That stops a
  # mistaken assignment (for example aws-dev-admin-ps on a prod account) from
  # working. Identity Center role names embed the permission set name.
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
          ArnNotLike = { "aws:PrincipalArn" = [
            "arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_aws-${env}-readonly-ps_*",
            "arn:aws:iam::*:role/aws-reserved/sso.amazonaws.com/*AWSReservedSSO_aws-${env}-admin-ps_*",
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

  # Data perimeter (RCP), from AWS's data-perimeter examples. S3, SQS, KMS,
  # Secrets Manager and STS resources answer only to principals in the org,
  # to AWS services acting for the org, and only over TLS. A resource a
  # vendor must reach (a bucket a SaaS reads, a role it assumes) carries the
  # tag jumpstart:external-access=true. Web identity and SAML sign-in (GitHub
  # OIDC, Identity Center) aren't in the action list, so they still work.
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

  # The boundary allows everything except the guardrails, so it limits what a
  # bounded principal can grant, not what it can do day to day.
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
