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

output "existing" {
  description = "What was there before Jumpstart, for the stack to import: each resource's key -> its import ID. Empty without existing_setup."
  value = {
    org_settings = { for i in range(local.existing && local.gh.manage_org_settings ? 1 : 0) : tostring(i) => local.gh.org }
    repos        = { for n, r in local.live : n => n }
    members = { for login in keys(local.gh.members) : login => "${local.gh.org}:${login}"
    if local.existing && contains([for u in local.org_now.users : lower(u.login)], lower(login)) }
    environments = { for k, e in local.environments : k => "${e.repo}:${e.env}"
    if contains(try(data.github_repository_environments.existing[e.repo].environments[*].name, []), e.env) }
  }
}
