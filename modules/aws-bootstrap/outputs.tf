output "state_bucket" {
  description = "Name of the Terraform state bucket, for every stack's backend.hcl."
  value       = aws_s3_bucket.state.bucket
}

output "plan_role_arn" {
  value = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  value = aws_iam_role.apply.arn
}

output "release_role_arn" {
  description = "What a release signs in as, or null when nothing deploys from release tags."
  value       = one(aws_iam_role.release[*].arn)
}

output "oidc_provider_arn" {
  value = aws_iam_openid_connect_provider.github.arn
}

output "plan_workflows" {
  description = "The workflows the plan role accepts, read back from its trust policy."
  value       = jsondecode(aws_iam_role.plan.assume_role_policy).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:job_workflow_ref"]
}

output "apply_workflows" {
  description = "The workflows the apply and release roles accept, read back from their trust policies. Empty for the apply role until strict is on."
  value = {
    apply   = try(jsondecode(aws_iam_role.apply.assume_role_policy).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:job_workflow_ref"], [])
    release = flatten([for r in aws_iam_role.release : jsondecode(r.assume_role_policy).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:job_workflow_ref"]])
  }
}

output "trusted_subjects" {
  description = "GitHub OIDC subjects each CI role accepts, read back from the trust policies."
  value = {
    plan  = jsondecode(aws_iam_role.plan.assume_role_policy).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:sub"]
    apply = jsondecode(aws_iam_role.apply.assume_role_policy).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:sub"]
    release = flatten([for r in aws_iam_role.release :
      jsondecode(r.assume_role_policy).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:sub"]
    ])
  }
}
