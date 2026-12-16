# Bootstrap: the Terraform state bucket, GitHub's OIDC provider and the two CI
# roles, all in the management account. Every other stack depends on these.
# The first apply runs locally with the temporary admin and local state; the
# state then moves into the bucket it created (see the starter stack).

data "aws_caller_identity" "current" {}

locals {
  bucket     = format(var.aws.state_bucket_format, data.aws_caller_identity.current.account_id)
  bucket_arn = "arn:aws:s3:::${local.bucket}"
  github     = "token.actions.githubusercontent.com"
}

# ---- State bucket ----------------------------------------------------------
# S3-managed encryption (free) instead of a KMS key ($1 a month each). Locking
# uses Terraform's native S3 lock files, so there is no DynamoDB table.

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
# No cloud keys in GitHub. Plan can read everything and write only lock files;
# apply is the one principal that changes the organization. Both names match
# the SCP's protected-role pattern, so member accounts can't alter CI roles.

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.github}"
  client_id_list = ["sts.amazonaws.com"]
  tags           = var.tags
}

locals {
  trust = { for role, subjects in {
    plan  = var.ci.plan_subjects
    apply = var.ci.apply_subjects
    } : role => jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Action    = "sts:AssumeRoleWithWebIdentity"
        Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
        Condition = {
          StringEquals = { "${local.github}:aud" = "sts.amazonaws.com" }
          # Like, not Equals: release subjects end in a tag pattern (refs/tags/v*).
          StringLike = { "${local.github}:sub" = subjects }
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

resource "aws_iam_role" "apply" {
  name                 = var.ci.apply_role
  description          = "Terraform apply from GitHub Actions, main branch only."
  assume_role_policy   = local.trust.apply
  max_session_duration = 3600
  tags                 = var.tags
}

# Apply manages the Organization, Identity Center, IAM and StackSets, so it
# needs admin in the management account. SCPs never limit this account; the
# guard is the trust policy above and the reviewed merge to main.
resource "aws_iam_role_policy_attachment" "apply_admin" {
  role       = aws_iam_role.apply.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}
