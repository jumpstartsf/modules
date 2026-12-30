# Turns AWS events into emails a person can read. An EventBridge rule can send an
# event straight to an SNS topic, but the email is then raw JSON and its subject
# is always "AWS Notification Message". Here the rule starts a Step Functions
# workflow, which writes the subject and the text (email.jsonata) and sends them
# through the topic.
#
# If writing or sending fails, the workflow sends the raw event instead, so a
# mistake in email.jsonata never costs an alert.

locals {
  # SNS now and then refuses a request for a moment.
  retry = [{ ErrorEquals = ["States.TaskFailed"], IntervalSeconds = 2, MaxAttempts = 4, BackoffRate = 2 }]

  definition = {
    Comment       = "Writes an email about an AWS event and sends it. Managed by Jumpstart."
    QueryLanguage = "JSONata"
    StartAt       = "Email"
    States = {
      # Only a Parallel, Map or Task state can catch an error, so this one wraps the two steps.
      Email = {
        Type      = "Parallel"
        Arguments = { event = "{% $states.input %}", names = var.account_names }
        Branches = [{
          StartAt = "Write"
          States = {
            Write = {
              Type   = "Pass"
              Output = "{% ${trimspace(file("${path.module}/email.jsonata"))} %}"
              Next   = "Send"
            }
            Send = {
              Type     = "Task"
              Resource = "arn:aws:states:::sns:publish"
              Arguments = {
                TopicArn = var.topic_arn
                Subject  = "{% $states.input.subject %}"
                Message  = "{% $states.input.message %}"
              }
              Retry = local.retry
              End   = true
            }
          }
        }]
        Catch = [{ ErrorEquals = ["States.ALL"], Output = "{% $states.input %}", Next = "SendRaw" }]
        End   = true
      }
      SendRaw = {
        Type     = "Task"
        Resource = "arn:aws:states:::sns:publish"
        Arguments = {
          TopicArn = var.topic_arn
          Subject  = "AWS alert (raw)"
          Message  = "{% 'This alert could not be turned into a readable email, so here is what AWS sent.\\n\\n' & $substring($string($states.input, true), 0, 60000) %}"
        }
        Retry = local.retry
        End   = true
      }
    }
  }
}

resource "aws_sfn_state_machine" "this" {
  name       = var.emails.workflow
  role_arn   = aws_iam_role.workflow.arn
  definition = jsonencode(local.definition)
  tags       = var.tags
}

resource "aws_iam_role" "workflow" {
  name        = var.emails.workflow_role
  description = "Sends alert emails. Managed by Jumpstart."
  tags        = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "states.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id } }
    }]
  })
}

resource "aws_iam_role_policy" "workflow" {
  name = "send"
  role = aws_iam_role.workflow.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [{ Effect = "Allow", Action = ["sns:Publish"], Resource = var.topic_arn }],
      [for k in [var.kms_key_arn] : { Effect = "Allow", Action = ["kms:Decrypt", "kms:GenerateDataKey"], Resource = k } if k != null],
    )
  })
}

resource "aws_iam_role" "start" {
  name        = var.emails.start_role
  description = "EventBridge starts the workflow that sends alert emails. Managed by Jumpstart."
  tags        = var.tags
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "events.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id } }
    }]
  })
}

resource "aws_iam_role_policy" "start" {
  name = "start"
  role = aws_iam_role.start.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["states:StartExecution"], Resource = aws_sfn_state_machine.this.arn }]
  })
}

data "aws_caller_identity" "current" {}
