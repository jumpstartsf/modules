output "team_ids" {
  description = "Team slug -> team ID."
  value       = { for k, t in github_team.this : k => t.id }
}

output "repos" {
  description = "Managed repo -> full name."
  value       = { for k, r in github_repository.this : k => r.full_name }
}

output "environments" {
  description = "<repo>/<env> -> the branches and tags that may deploy to that GitHub environment."
  value       = { for k, e in local.environments : k => { branches = e.branches, tags = e.tags } }
}

output "variables" {
  description = "<repo>/<env>/<NAME> and <repo>/<NAME> -> value: the environment and repository variables set."
  value = merge(
    { for k, v in local.environment_variables : k => v.value },
    { for k, v in local.repo_variables : k => v.value },
  )
}
