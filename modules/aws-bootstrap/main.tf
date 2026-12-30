# Where a new organization starts: the Terraform state bucket, GitHub sign-in
# and the CI roles, all in the management account. Every other stack needs
# these, so apply this one first, by hand (see the starter's bootstrap stack).

data "aws_caller_identity" "current" {}

locals {
  bucket     = format(var.aws.state_bucket_format, data.aws_caller_identity.current.account_id)
  bucket_arn = "arn:aws:s3:::${local.bucket}"
  github     = "token.actions.githubusercontent.com"
}

# ---- State bucket ----------------------------------------------------------
# Locks with Terraform's own S3 lock files.

resource "aws_s3_bucket" "state" {
  bucket = local.bucket
  tags   = var.tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.state]
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [local.bucket_arn, "${local.bucket_arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.state]
}

# ---- GitHub OIDC and CI roles ----------------------------------------------
# CI signs in with GitHub OIDC, so no keys are stored. The plan role only
# reads, the apply role changes the organization, and the release role reaches
# only its environments' state.

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.github}"
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags

  lifecycle {
    # An account has one provider for GitHub. One that was there first keeps
    # its audiences and tags.
    ignore_changes = [client_id_list, tags, tags_all]
  }
}

locals {
  # The apply role's is empty until strict is on.
  trusted_workflows = {
    plan    = var.ci.plan_workflows
    apply   = var.ci.apply_workflows
    release = var.ci.release_workflows
  }
  trust = { for role, subjects in {
    plan    = var.ci.plan_subjects
    apply   = var.ci.apply_subjects
    release = var.ci.release_subjects
    } : role => jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Action    = "sts:AssumeRoleWithWebIdentity"
        Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
        Condition = {
          StringEquals = { "${local.github}:aud" = "sts.amazonaws.com" }
          # Like, not Equals: release subjects end in a pattern (refs/tags/v*).
          # A role also names the workflows it trusts, whichever run calls them:
          # a pull request can change its own workflow files, and other jobs run
          # in the infra environment.
          StringLike = merge(
            { "${local.github}:sub" = subjects },
            { for workflows in [local.trusted_workflows[role]] : "${local.github}:job_workflow_ref" => workflows if length(workflows) > 0 },
          )
        }
      }]
  }) }
}

resource "aws_iam_role" "plan" {
  name                 = var.ci.plan_role
  description          = "Terraform plan from GitHub Actions: read-only, plus state lock files."
  assume_role_policy   = local.trust.plan
  max_session_duration = 3600
  tags                 = var.tags
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_role_policy" "plan_state_lock" {
  name = "terraform-state-lock"
  role = aws_iam_role.plan.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "LockFilesOnly"
      Effect   = "Allow"
      Action   = ["s3:PutObject", "s3:DeleteObject"]
      Resource = "${local.bucket_arn}/*.tflock"
    }]
  })
}

# A plan reads the current state only. Old versions can still hold a secret that
# has since been taken out of the state, until the bucket's lifecycle rule
# deletes them.
resource "aws_iam_role_policy" "plan_no_old_state" {
  name = "terraform-state-no-old-versions"
  role = aws_iam_role.plan.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "CurrentStateOnly"
      Effect   = "Deny"
      Action   = "s3:GetObjectVersion*"
      Resource = "${local.bucket_arn}/*"
    }]
  })
}

# Settings, and the state: nothing else that is stored in the account.
resource "aws_iam_role_policy" "plan_no_data" {
  name = "no-data"
  role = aws_iam_role.plan.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(try(var.ci.plan_denies, []), [{
      Sid         = "NoFilesButState"
      Effect      = "Deny"
      Action      = ["s3:GetObject", "s3:GetObjectVersion"]
      NotResource = concat(["${local.bucket_arn}/*"], [for b in try(var.ci.plan_buckets, []) : "arn:aws:s3:::${b}/*"])
    }])
  })
}

resource "aws_iam_role" "apply" {
  name                 = var.ci.apply_role
  description          = "Terraform apply from GitHub Actions, main branch only."
  assume_role_policy   = local.trust.apply
  max_session_duration = 3600
  tags                 = var.tags
}

# Managing the organization needs admin here. The trust policy above limits who
# can use the role.
resource "aws_iam_role_policy_attachment" "apply_admin" {
  role       = aws_iam_role.apply.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# A release applies only its own environments' stacks, in their own accounts.
# In this account it needs their state, and reads which accounts there are.
resource "aws_iam_role" "release" {
  count                = length(var.ci.release_subjects) > 0 ? 1 : 0
  name                 = var.ci.release_role
  description          = "Terraform apply of a release from GitHub Actions: its environments' state only."
  assume_role_policy   = local.trust.release
  max_session_duration = 3600
  tags                 = var.tags
}

resource "aws_iam_role_policy" "release_state" {
  count = length(aws_iam_role.release)
  name  = "terraform-release-state"
  role  = aws_iam_role.release[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "FindState"
        Effect   = "Allow"
        Action   = "s3:ListBucket"
        Resource = local.bucket_arn
      },
      {
        Sid      = "OwnState"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = [for k in var.ci.release_state_keys : "${local.bucket_arn}/${k}"]
      },
      {
        Sid      = "OwnLocks"
        Effect   = "Allow"
        Action   = "s3:DeleteObject"
        Resource = [for k in var.ci.release_state_keys : "${local.bucket_arn}/${k}.tflock"]
      },
      {
        Sid      = "ReadAccounts"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${local.bucket_arn}/aws-org/mgmt/terraform.tfstate"
      },
    ]
  })
}
