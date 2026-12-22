# The SIEM add-on (docs/siem.md), in the account that holds the org's logs.
# aws-log-archive calls this when features.security.siem is on.
#
#   aws-security-siem-collect-fn   every 5 minutes: reads GitHub, Google and
#                                  Cloudflare, and notices a source that stopped
#   aws-security-siem-webhook-fn   GitHub's webhooks, over a public URL; keeps
#                                  only what GitHub signed
#   aws-security-siem-detect-fn    each new object in the archive: runs the
#                                  rules, sends alerts, fills person search
#   aws-security-siem-search-fn    answers Jumpstart's app: which sources are
#                                  connected, and one person's activity
#   aws-security-siem-activity-ddb person search's rows (a year), and state
#   aws-security-jumpstart-siem-search-role
#                                  what Jumpstart's app signs in as; it may
#                                  call the search function and nothing else
#
# Raw events go into the archive bucket under siem/, locked like the rest.
# Credentials for GitHub, Google and Cloudflare are SSM parameters the client's
# own setup scripts write; Terraform never sees them. All four functions share
# one zip of plain Node.js (src/), with no packages to keep patched.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id    = data.aws_caller_identity.current.account_id
  region        = data.aws_region.current.region
  name          = var.siem.name
  runtime       = "nodejs24.x"
  source_files  = fileset("${path.module}/src", "*.mjs")
  parameter_arn = "arn:aws:ssm:${local.region}:${local.account_id}:parameter${var.siem.parameters}"

  functions = {
    collect = { description = "Reads GitHub, Google and Cloudflare every 5 minutes.", timeout = 240, memory = 512 }
    detect  = { description = "Runs the SIEM's rules over each new object in the log archive.", timeout = 120, memory = 1024 }
    webhook = { description = "Takes the client's GitHub App webhooks and keeps what GitHub signed.", timeout = 15, memory = 256 }
    search  = { description = "Answers Jumpstart's app: source status and person search.", timeout = 30, memory = 256 }
  }

  # What each function may do. None can delete or change anything it wrote.
  statements = {
    table_read    = { Effect = "Allow", Action = ["dynamodb:GetItem", "dynamodb:Query"], Resource = aws_dynamodb_table.this.arn }
    table_write   = { Effect = "Allow", Action = ["dynamodb:BatchWriteItem"], Resource = aws_dynamodb_table.this.arn }
    archive_read  = { Effect = "Allow", Action = ["s3:GetObject"], Resource = "${var.archive_bucket.arn}/*" }
    archive_write = { Effect = "Allow", Action = ["s3:PutObject"], Resource = "${var.archive_bucket.arn}/${var.siem.prefix}github/*" }
    send = {
      Effect    = "Allow"
      Action    = ["events:PutEvents"]
      Resource  = "arn:aws:events:${local.region}:${local.account_id}:event-bus/default"
      Condition = { StringEquals = { "events:source" = var.siem.event.source } }
    }
  }
  permissions = {
    collect = [
      local.statements.table_read, local.statements.table_write, local.statements.send,
      { Effect = "Allow", Action = ["s3:PutObject"], Resource = [for s in ["github", "google", "cloudflare"] : "${var.archive_bucket.arn}/${var.siem.prefix}${s}/*"] },
      { Effect = "Allow", Action = ["ssm:GetParameter"], Resource = [for s in ["github", "google", "cloudflare"] : "${local.parameter_arn}/${s}"] },
    ]
    detect = [local.statements.table_read, local.statements.table_write, local.statements.send, local.statements.archive_read]
    # Faces the internet, so it can't read the app's key or anything it kept.
    webhook = [
      local.statements.archive_write,
      { Effect = "Allow", Action = ["ssm:GetParameter"], Resource = ["${local.parameter_arn}/github-webhook"] },
    ]
    search = [
      local.statements.table_read, local.statements.table_write,
      { Effect = "Allow", Action = ["s3:PutObject"], Resource = ["${var.archive_bucket.arn}/${var.siem.prefix}search/*"] },
    ]
  }
}

# ---- Code ----------------------------------------------------------------------
# expected.json is what the rules compare against, from jumpstart.yaml. It goes
# in the zip because environment variables stop at 4 KB.

data "archive_file" "code" {
  type             = "zip"
  output_path      = "${path.module}/build/siem.zip"
  output_file_mode = "0644"

  dynamic "source" {
    for_each = local.source_files
    content {
      filename = source.value
      content  = file("${path.module}/src/${source.value}")
    }
  }
  source {
    filename = "expected.json"
    content  = jsonencode(var.siem.expected)
  }
}

# ---- Functions --------------------------------------------------------------------

resource "aws_iam_role" "this" {
  for_each    = local.functions
  name        = "${local.name}-${each.key}-role"
  description = "The SIEM's ${each.key} function."
  tags        = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "this" {
  for_each = local.functions
  name     = "run"
  role     = aws_iam_role.this[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [{ Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.this[each.key].arn}:*" }],
      local.permissions[each.key],
    )
  })
}

resource "aws_cloudwatch_log_group" "this" {
  for_each          = local.functions
  name              = "/aws/lambda/${local.name}-${each.key}-fn"
  retention_in_days = 30
  tags              = var.tags
}

locals {
  environment = {
    TABLE          = aws_dynamodb_table.this.name
    BUCKET         = var.archive_bucket.id
    PARAMETERS     = var.siem.parameters
    EVENT_SOURCE   = var.siem.event.source
    EVENT_TYPE     = var.siem.event.detail_type
    KEEP_DAYS      = tostring(var.siem.keep_days)
    ACCOUNT        = local.account_id
    COLLECTOR_ROLE = "${local.name}-collect-role"
  }
}

# On its own, because the others are told its URL.
resource "aws_lambda_function" "webhook" {
  function_name    = "${local.name}-webhook-fn"
  description      = local.functions.webhook.description
  role             = aws_iam_role.this["webhook"].arn
  runtime          = local.runtime
  architectures    = ["arm64"]
  handler          = "index.webhook"
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  timeout          = local.functions.webhook.timeout
  memory_size      = local.functions.webhook.memory
  tags             = var.tags

  environment {
    variables = local.environment
  }

  depends_on = [aws_iam_role_policy.this]
}

# GitHub can't sign in to AWS, so the URL is public and the function checks
# GitHub's signature instead. The provider adds the two public-access
# permissions a URL without sign-in needs.
resource "aws_lambda_function_url" "webhook" {
  function_name      = aws_lambda_function.webhook.function_name
  authorization_type = "NONE"
}

resource "aws_lambda_function" "this" {
  for_each         = { for k, f in local.functions : k => f if k != "webhook" }
  function_name    = "${local.name}-${each.key}-fn"
  description      = each.value.description
  role             = aws_iam_role.this[each.key].arn
  runtime          = local.runtime
  architectures    = ["arm64"]
  handler          = "index.${each.key}"
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  timeout          = each.value.timeout
  memory_size      = each.value.memory
  tags             = var.tags

  environment {
    variables = merge(local.environment, { WEBHOOK_URL = aws_lambda_function_url.webhook.function_url })
  }

  depends_on = [aws_iam_role_policy.this]
}

# ---- What runs them ------------------------------------------------------------------

resource "aws_cloudwatch_event_rule" "collect" {
  name                = "${local.name}-collect-rule"
  description         = "Runs the SIEM's collector every 5 minutes."
  schedule_expression = "rate(5 minutes)"
  tags                = var.tags
}

resource "aws_cloudwatch_event_target" "collect" {
  rule      = aws_cloudwatch_event_rule.collect.name
  target_id = "collect"
  arn       = aws_lambda_function.this["collect"].arn
}

resource "aws_lambda_permission" "collect" {
  statement_id  = "EveryFiveMinutes"
  function_name = aws_lambda_function.this["collect"].function_name
  action        = "lambda:InvokeFunction"
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.collect.arn
}

resource "aws_lambda_permission" "detect" {
  statement_id   = "NewArchiveObjects"
  function_name  = aws_lambda_function.this["detect"].function_name
  action         = "lambda:InvokeFunction"
  principal      = "s3.amazonaws.com"
  source_arn     = var.archive_bucket.arn
  source_account = local.account_id
}

resource "aws_s3_bucket_notification" "archive" {
  bucket = var.archive_bucket.id

  dynamic "lambda_function" {
    for_each = { trail = "AWSLogs/", siem = var.siem.prefix }
    content {
      id                  = "${local.name}-${lambda_function.key}"
      lambda_function_arn = aws_lambda_function.this["detect"].arn
      events              = ["s3:ObjectCreated:*"]
      filter_prefix       = lambda_function.value
      filter_suffix       = ".json.gz"
    }
  }

  depends_on = [aws_lambda_permission.detect]
}

# A rule that crashes would otherwise fail in silence. Lambda retries twice
# first. Alarms already reach Jumpstart (monitoring.forward).
resource "aws_cloudwatch_metric_alarm" "errors" {
  for_each            = toset(["collect", "detect"])
  alarm_name          = "${local.name}-${each.key}-errors-alarm"
  alarm_description   = "The SIEM's ${each.key} function is failing, so some events may go unchecked. Its log group says why."
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = aws_lambda_function.this[each.key].function_name }
  statistic           = "Sum"
  period              = 900
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  tags                = var.tags
}

# ---- Table ------------------------------------------------------------------------------
# pk: a person (email, aws-root, aws:<user>, github:<login>), or #state,
# #alerts and #searches. sk: the time first, so a query is a time range. The
# archive holds the full record; this can be rebuilt from it.

#trivy:ignore:AVD-AWS-0025 AWS's own key: the table repeats what the locked archive holds, and the roles above are its only readers
resource "aws_dynamodb_table" "this" {
  name                        = var.siem.table
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "pk"
  range_key                   = "sk"
  deletion_protection_enabled = false # turning the add-on off removes it; the archive stays
  tags                        = var.tags

  attribute {
    name = "pk"
    type = "S"
  }
  attribute {
    name = "sk"
    type = "S"
  }
  ttl {
    attribute_name = "expires"
    enabled        = true
  }
  server_side_encryption {
    enabled = true
  }
  point_in_time_recovery {
    enabled = true
  }
}

# ---- Person search from Jumpstart's app ----------------------------------------------------
# Jumpstart's staff can use the hub's reader role, so this trusts the app's own
# role instead. Who may search is checked again inside the function. The name
# matches aws-*-jumpstart-*-role, so the baseline SCP lets only CI change it.
# The tag lets it through the data perimeter RCP.

resource "aws_iam_role" "app" {
  name                 = var.siem.search.role
  description          = "Jumpstart's app asks the SIEM's search function through this. It can do nothing else."
  max_session_duration = 3600
  tags                 = merge(var.tags, { "jumpstart:external-access" = "true" })
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = var.siem.search.trusted_principal }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "sts:ExternalId" = var.siem.search.external_id } }
    }]
  })
}

resource "aws_iam_role_policy" "app" {
  name = "ask-the-search-function"
  role = aws_iam_role.app.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = aws_lambda_function.this["search"].arn
    }]
  })
}
