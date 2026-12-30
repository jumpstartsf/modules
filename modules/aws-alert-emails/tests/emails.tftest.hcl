# What the workflow does and may do. The emails themselves are tested in test/
# (node --test).

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock-role" }
  }
  mock_resource "aws_sfn_state_machine" {
    defaults = { arn = "arn:aws:states:us-west-2:111111111111:stateMachine:mock-sfn" }
  }
}

variables {
  emails        = { workflow = "aws-mgmt-test-sfn", workflow_role = "aws-mgmt-test-sfn-role", start_role = "aws-mgmt-test-start-role" }
  topic_arn     = "arn:aws:sns:us-west-2:111111111111:aws-mgmt-test-sns"
  account_names = { "123456789012" = "acme \"prod\" & more" }
}

run "sends_the_email_or_the_raw_event" {
  command = apply

  assert {
    condition     = jsondecode(aws_sfn_state_machine.this.definition).States.Email.Catch[0].ErrorEquals[0] == "States.ALL" && jsondecode(aws_sfn_state_machine.this.definition).States.Email.Catch[0].Next == "SendRaw"
    error_message = "Whatever goes wrong with the email, the raw event is sent instead."
  }
  assert {
    condition     = jsondecode(aws_sfn_state_machine.this.definition).States.SendRaw.Arguments.TopicArn == var.topic_arn && jsondecode(aws_sfn_state_machine.this.definition).States.Email.Branches[0].States.Send.Arguments.TopicArn == var.topic_arn
    error_message = "Both kinds of email go to the topic."
  }
  assert {
    condition     = jsondecode(aws_sfn_state_machine.this.definition).States.Email.Arguments.names["123456789012"] == var.account_names["123456789012"]
    error_message = "The email gets the accounts' names, whatever characters they hold."
  }
  assert {
    condition = alltrue([for e in [
      jsondecode(aws_sfn_state_machine.this.definition).States.Email.Branches[0].States.Write.Output,
      jsondecode(aws_sfn_state_machine.this.definition).States.SendRaw.Arguments.Message,
    ] : startswith(e, "{% ") && endswith(e, " %}") && length(split("%}", e)) == 2])
    error_message = "Step Functions runs an expression only when it starts with {% and ends with %}."
  }
  assert {
    condition     = length(jsondecode(aws_iam_role_policy.workflow.policy).Statement) == 1 && jsondecode(aws_iam_role_policy.workflow.policy).Statement[0].Resource == var.topic_arn
    error_message = "The workflow may publish to its topic and do nothing else."
  }
  assert {
    condition     = jsondecode(aws_iam_role_policy.start.policy).Statement[0].Resource == output.target.arn
    error_message = "EventBridge may start this workflow only."
  }
}

run "encrypted_topic" {
  command = apply
  variables {
    kms_key_arn = "arn:aws:kms:us-west-2:111111111111:key/00000000-0000-0000-0000-000000000000"
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.workflow.policy).Statement[1].Resource == var.kms_key_arn
    error_message = "With an encrypted topic, the workflow may use its key."
  }
}
