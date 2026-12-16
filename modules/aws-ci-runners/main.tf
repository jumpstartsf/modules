# CodeBuild-hosted GitHub Actions runners in the client's shared-ci account.
#
# One CodeBuild project per runner class (today only light, on Lambda
# compute). A job whose label is codebuild-<project>-<run id>-<attempt>
# queues; GitHub tells CodeBuild through the project's org webhook; CodeBuild
# starts a fresh build that registers as a one-job runner, runs the job and
# ends. AWS runs the machines; nothing here needs patching.
#
# GitHub access is a CodeConnections connection to the AWS Connector for
# GitHub app. It starts PENDING: someone opens it in the console once and
# installs the app on the org. Webhooks are made only once
# ci.runners.codebuild.connected is true, so the first apply never fails on
# a connection nobody has approved yet.
#
# The runners hold no AWS access of their own: the role can write its logs
# and use the connection, nothing else. Jobs still sign in to each account
# with GitHub OIDC as that account's CI role.

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_region" "current" {}

locals {
  account   = data.aws_caller_identity.current.account_id
  partition = data.aws_partition.current.partition
  region    = data.aws_region.current.region
  lambda    = { for k, p in var.runners.projects : k => endswith(p.environment_type, "_LAMBDA_CONTAINER") }
  # Only the org's repos Jumpstart manages may start a runner here.
  repo_pattern = "^(${join("|", [for r in var.runners.repositories : replace(r, ".", "\\.")])})$"
}

resource "aws_codeconnections_connection" "github" {
  name          = var.runners.connection
  provider_type = "GitHub"
  tags          = var.tags
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account]
    }
  }
}

resource "aws_iam_role" "runner" {
  name               = var.runners.role
  description        = "CodeBuild-hosted GitHub Actions runners: logs and the GitHub connection only. Jobs reach AWS with GitHub OIDC."
  assume_role_policy = data.aws_iam_policy_document.trust.json
  tags               = var.tags
}

data "aws_iam_policy_document" "runner" {
  statement {
    sid     = "Logs"
    actions = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = flatten([for p in values(var.runners.projects) : [
      "arn:${local.partition}:logs:${local.region}:${local.account}:log-group:${p.log_group}",
      "arn:${local.partition}:logs:${local.region}:${local.account}:log-group:${p.log_group}:*",
    ]])
  }
  statement {
    sid       = "GitHubConnection"
    actions   = ["codeconnections:GetConnectionToken", "codeconnections:GetConnection", "codeconnections:UseConnection"]
    resources = [aws_codeconnections_connection.github.arn]
  }
}

resource "aws_iam_role_policy" "runner" {
  name   = "runner"
  role   = aws_iam_role.runner.id
  policy = data.aws_iam_policy_document.runner.json
}

resource "aws_cloudwatch_log_group" "runner" {
  for_each          = var.runners.projects
  name              = each.value.log_group
  retention_in_days = var.runners.log_retention_days
  tags              = var.tags
}

resource "aws_codebuild_project" "runner" {
  for_each     = var.runners.projects
  name         = each.value.name
  description  = "GitHub Actions runner for Jumpstart's ${each.key} jobs in ${var.runners.github_org}. Label: codebuild-${each.value.name}-<run id>-<attempt>."
  service_role = aws_iam_role.runner.arn
  # Lambda builds can't take a build timeout (15 minutes at most); the
  # provider ignores this for them.
  build_timeout = local.lambda[each.key] ? null : 60

  source {
    type     = "GITHUB"
    location = "CODEBUILD_DEFAULT_WEBHOOK_SOURCE_LOCATION"
    auth {
      type     = "CODECONNECTIONS"
      resource = aws_codeconnections_connection.github.arn
    }
  }

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    type                        = each.value.environment_type
    compute_type                = each.value.compute_type
    image                       = each.value.image
    image_pull_credentials_type = "CODEBUILD"
    privileged_mode             = false
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.runner[each.key].name
    }
  }

  tags = var.tags

  depends_on = [aws_iam_role_policy.runner]
}

# One org webhook per project: it starts a build for each queued job of a
# managed repo. CodeBuild picks only jobs whose label names this project.
resource "aws_codebuild_webhook" "runner" {
  for_each     = var.runners.connected ? var.runners.projects : {}
  project_name = aws_codebuild_project.runner[each.key].name
  build_type   = "BUILD"

  scope_configuration {
    name  = var.runners.github_org
    scope = "GITHUB_ORGANIZATION"
  }

  filter_group {
    filter {
      type    = "EVENT"
      pattern = "WORKFLOW_JOB_QUEUED"
    }
    filter {
      type    = "REPOSITORY_NAME"
      pattern = local.repo_pattern
    }
  }

  lifecycle {
    precondition {
      condition     = aws_codeconnections_connection.github.connection_status == "AVAILABLE"
      error_message = "The GitHub connection ${var.runners.connection} isn't AVAILABLE yet. Open it in the AWS console (Developer Tools > Settings > Connections) in the shared-ci account, choose Update pending connection and install the AWS Connector for GitHub app on ${var.runners.github_org}, then apply again."
    }
  }
}
