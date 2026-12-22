# The org's log archive, in the account that holds the logs (security-audit
# unless a client split out security-logs), plus the organization trail that
# writes into it from the management account (unless logs.org_trail is
# false).
#
#   archive bucket  CloudTrail. Object Lock on every object: GOVERNANCE or
#                   COMPLIANCE for retention_days, then deleted.
#   network bucket  load balancer access logs and VPC flow logs. Versioned
#                   and protected by the baseline SCP, not Object Lock: ELB
#                   writes only with SSE-S3, and neither ELB nor flow logs
#                   document Object Lock support.
#   evidence bucket the SOC 2 evidence locker, when logs.evidence is set
#                   (docs/soc2.md): one JSON snapshot a night from the ci
#                   repo's nightly workflow, locked like the archive for its
#                   own retention_days. Only aws-security-evidence-role may
#                   write it, and that role may do nothing else;
#                   aws-security-evidence-reader-role only reads it, for the
#                   auditor export.
#
# With logs.siem set, the SIEM add-on (../aws-siem, docs/siem.md) runs here too:
# it reads each new object in the archive bucket and keeps its own under siem/.
#
# Every name matches aws-security-*-logs-*-s3, so the baseline SCP stops anyone
# but CI changing their settings and anyone at all deleting their objects.
# Objects move to Glacier Instant Retrieval after archive_after_days. S3 skips
# objects under 128 KB, which Glacier IR would bill as 128 KB anyway, so most
# small log files rightly stay in Standard.

data "aws_caller_identity" "logs" {}
data "aws_caller_identity" "mgmt" {
  provider = aws.mgmt
}
data "aws_region" "current" {}

locals {
  archive_name = format(var.aws.log_bucket_format, var.logs.name, data.aws_caller_identity.logs.account_id)
  network_name = format(var.aws.log_bucket_format, "network", data.aws_caller_identity.logs.account_id)
  trail_arn    = "arn:aws:cloudtrail:${data.aws_region.current.region}:${data.aws_caller_identity.mgmt.account_id}:trail/${var.logs.trail}"
  evidence     = try(var.logs.evidence, null)
  buckets = merge(
    {
      archive = local.archive_name
      network = local.network_name
    },
    local.evidence == null ? {} : { evidence = format(var.aws.log_bucket_format, local.evidence.name, data.aws_caller_identity.logs.account_id) },
  )
  # Days each bucket keeps an object. The lock ends a day before expiry.
  retention_days = {
    archive  = var.logs.retention_days
    network  = var.logs.retention_days
    evidence = try(local.evidence.retention_days, 0)
  }
}

resource "aws_s3_bucket" "this" {
  for_each            = local.buckets
  bucket              = each.value
  object_lock_enabled = contains(["archive", "evidence"], each.key)
  tags                = var.tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each                = local.buckets
  bucket                  = aws_s3_bucket.this[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.this[each.key].id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.this[each.key].id
  versioning_configuration {
    status = "Enabled"
  }
}

# SSE-S3: the only encryption ELB access logs accept.
resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.this[each.key].id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_object_lock_configuration" "archive" {
  bucket = aws_s3_bucket.this["archive"].id
  rule {
    default_retention {
      mode = var.logs.lock_mode
      days = var.logs.retention_days
    }
  }
  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_object_lock_configuration" "evidence" {
  count  = local.evidence == null ? 0 : 1
  bucket = aws_s3_bucket.this["evidence"].id
  rule {
    default_retention {
      mode = local.evidence.lock_mode
      days = local.evidence.retention_days
    }
  }
  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.this[each.key].id

  rule {
    id     = "retention"
    status = "Enabled"
    filter {}

    # Snapshots are a few KB, which Glacier IR would bill as 128 KB.
    dynamic "transition" {
      for_each = each.key == "evidence" ? [] : [1]
      content {
        days          = var.logs.archive_after_days
        storage_class = "GLACIER_IR"
      }
    }
    # A day past the lock, so the lock has always expired first.
    expiration {
      days = local.retention_days[each.key] + 1
    }
    noncurrent_version_expiration {
      noncurrent_days = 1
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_policy" "archive" {
  bucket = aws_s3_bucket.this["archive"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      local.deny_insecure["archive"],
      {
        Sid       = "TrailAclCheck"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = aws_s3_bucket.this["archive"].arn
        Condition = { StringEquals = { "aws:SourceArn" = local.trail_arn } }
      },
      {
        Sid       = "TrailWrite"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource = [
          "${aws_s3_bucket.this["archive"].arn}/AWSLogs/${data.aws_caller_identity.mgmt.account_id}/*",
          "${aws_s3_bucket.this["archive"].arn}/AWSLogs/${var.org_id}/*",
        ]
        Condition = { StringEquals = { "aws:SourceArn" = local.trail_arn } }
      },
    ]
  })
  depends_on = [aws_s3_bucket_public_access_block.this]
}

resource "aws_s3_bucket_policy" "network" {
  bucket = aws_s3_bucket.this["network"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      local.deny_insecure["network"],
      {
        Sid       = "FlowLogsAclCheck"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = ["s3:GetBucketAcl", "s3:ListBucket"]
        Resource  = aws_s3_bucket.this["network"].arn
        Condition = { StringEquals = { "aws:SourceOrgID" = var.org_id } }
      },
      {
        Sid       = "FlowLogsWrite"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.this["network"].arn}/flow/*"
        Condition = { StringEquals = { "aws:SourceOrgID" = var.org_id } }
      },
      ], length(var.workload_account_ids) == 0 ? [] : [{
        Sid       = "LoadBalancerLogsWrite"
        Effect    = "Allow"
        Principal = { Service = "logdelivery.elasticloadbalancing.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = [for a in var.workload_account_ids : "${aws_s3_bucket.this["network"].arn}/alb/*/AWSLogs/${a}/*"]
    }])
  })
  depends_on = [aws_s3_bucket_public_access_block.this]
}

# Only the nightly job writes snapshots, and the SCP keeps anyone but CI from
# changing this policy, so nobody else can add to the record either.
resource "aws_s3_bucket_policy" "evidence" {
  count  = local.evidence == null ? 0 : 1
  bucket = aws_s3_bucket.this["evidence"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      local.deny_insecure["evidence"],
      {
        Sid       = "OnlyTheNightlyJobWrites"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.this["evidence"].arn}/*"
        Condition = { ArnNotEquals = { "aws:PrincipalArn" = aws_iam_role.evidence[0].arn } }
      },
    ]
  })
  depends_on = [aws_s3_bucket_public_access_block.this]
}

# The nightly workflow's role: GitHub OIDC from the ci repo's main branch (or
# its infra environment), allowed to add snapshots and nothing else. It
# can't read, overwrite a locked version, or delete.
resource "aws_iam_role" "evidence" {
  count                = local.evidence == null ? 0 : 1
  name                 = local.evidence.role
  description          = "Writes the SOC 2 evidence locker's nightly snapshot from GitHub Actions. Add only."
  max_session_duration = 3600
  tags                 = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = "arn:aws:iam::${data.aws_caller_identity.logs.account_id}:oidc-provider/token.actions.githubusercontent.com" }
      Condition = {
        StringEquals = { "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com" }
        StringLike   = { "token.actions.githubusercontent.com:sub" = local.evidence.subjects }
      }
    }]
  })
}

# The auditor export's role: the same trust, allowed to list and read
# snapshots and their locks, and nothing else. It can't add to the record.
resource "aws_iam_role" "evidence_reader" {
  count                = local.evidence == null ? 0 : 1
  name                 = local.evidence.reader_role
  description          = "Reads the SOC 2 evidence locker for the auditor export from GitHub Actions. Read only."
  max_session_duration = 3600
  tags                 = var.tags
  assume_role_policy   = aws_iam_role.evidence[0].assume_role_policy
}

resource "aws_iam_role_policy" "evidence_reader" {
  count = local.evidence == null ? 0 : 1
  name  = "read-snapshots"
  role  = aws_iam_role.evidence_reader[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "ListSnapshots"
        Effect    = "Allow"
        Action    = "s3:ListBucket"
        Resource  = aws_s3_bucket.this["evidence"].arn
        Condition = { StringLike = { "s3:prefix" = ["${local.evidence.prefix}*"] } }
      },
      {
        Sid      = "ReadSnapshots"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:GetObjectRetention"]
        Resource = "${aws_s3_bucket.this["evidence"].arn}/${local.evidence.prefix}*"
      },
    ]
  })
}

resource "aws_iam_role_policy" "evidence" {
  count = local.evidence == null ? 0 : 1
  name  = "add-snapshots"
  role  = aws_iam_role.evidence[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "AddSnapshots"
      Effect   = "Allow"
      Action   = "s3:PutObject"
      Resource = "${aws_s3_bucket.this["evidence"].arn}/${local.evidence.prefix}*"
    }]
  })
}

locals {
  deny_insecure = { for k, b in local.buckets : k => {
    Sid       = "DenyInsecureTransport"
    Effect    = "Deny"
    Principal = "*"
    Action    = "s3:*"
    Resource  = [aws_s3_bucket.this[k].arn, "${aws_s3_bucket.this[k].arn}/*"]
    Condition = { Bool = { "aws:SecureTransport" = "false" } }
  } }
}

# ---- Organization trail (management account) -----------------------------------
# Every account, every region, management events, with digest files so any
# change to a log file can be detected. Enterprise adds S3 object-level
# events, except on the log buckets themselves. The free scale has no trail
# (logs.org_trail false): each account keeps CloudTrail's free 90-day event
# history, and the archive bucket waits, empty, for the trail to be turned on.

moved {
  from = aws_cloudtrail.org
  to   = aws_cloudtrail.org[0]
}

resource "aws_cloudtrail" "org" {
  count                         = try(var.logs.org_trail, true) ? 1 : 0
  provider                      = aws.mgmt
  name                          = var.logs.trail
  s3_bucket_name                = aws_s3_bucket.this["archive"].id
  is_organization_trail         = true
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true
  tags                          = var.tags

  advanced_event_selector {
    name = "Management events"
    field_selector {
      field  = "eventCategory"
      equals = ["Management"]
    }
  }

  dynamic "advanced_event_selector" {
    for_each = var.logs.trail_data_events ? [1] : []
    content {
      name = "S3 object events, except the log buckets"
      field_selector {
        field  = "eventCategory"
        equals = ["Data"]
      }
      field_selector {
        field  = "resources.type"
        equals = ["AWS::S3::Object"]
      }
      field_selector {
        field           = "resources.ARN"
        not_starts_with = [for b in values(aws_s3_bucket.this) : "${b.arn}/"]
      }
    }
  }

  depends_on = [aws_s3_bucket_policy.archive, aws_s3_bucket_object_lock_configuration.archive]
}

# ---- SIEM add-on (docs/siem.md) -------------------------------------------------

module "siem" {
  count          = try(var.logs.siem, null) == null ? 0 : 1
  source         = "../aws-siem"
  siem           = var.logs.siem
  archive_bucket = { id = aws_s3_bucket.this["archive"].id, arn = aws_s3_bucket.this["archive"].arn }
  tags           = var.tags
  depends_on     = [aws_s3_bucket_policy.archive, aws_s3_bucket_object_lock_configuration.archive]
}
