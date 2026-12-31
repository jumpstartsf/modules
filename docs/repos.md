# Adding a repo

A repo goes in `jumpstart.yaml`, under `github.repos`, when Jumpstart manages or deploys something in it. Managed
upkeep doesn't need that: it works in every repo your [GitHub access app](github-access.md) is installed on.

## When a repo has to be in `jumpstart.yaml`

| You want | In `github.repos`? | What else |
| --- | --- | --- |
| Pull requests with new releases and vulnerability fixes | No | [Your app on the repo](#your-app-on-the-repo), `jumpstart.open_pull_requests: true`, and for fixes to your own libraries, [the workflows](#workflows-to-copy) |
| Its runs and pull requests in the app | No | Your app on the repo, and `jumpstart.read_github: true` |
| A new repo | **Yes** | Nothing. The apply creates it, because members can't create repos by default |
| Rules on `main`, required checks, and your teams' access | **Yes** | |
| To deploy a service or a site from it | **Yes** | Name the repo in the service too. The plan fails until both are there |
| Releases, or `auto_release` | **Yes** | The apply lets its release job ask your app for tags. Copy [the release files](releases.md#setting-it-up) |
| [Access requests](access-requests.md) for it | **Yes** | |

So when someone makes a repo that only holds code, there is nothing to do. Add it when it starts to deploy or
release, or when you want its rules managed.

## How to add it

In one pull request to your infrastructure repo:

```yaml
github:
  repos:
    web:
      required_checks: ["secrets / scan"]   # copy its workflow to the repo first
      # auto_release: true                  # a release on every merge

services:
  web: { repo: web }                        # only if a service deploys from it
```

The plan shows what the repo gets: its rules, teams, environments and variables. Merge it, and the apply does the rest,
AWS's side included. [Every setting](../modules/config/defaults.yaml) has a comment there.

**The repo exists already?** With [`existing_setup: true`](existing-setup.md), the plan takes it over as it is. Without it,
the plan would try to create the repo again, so add this to `infra/foundation/github/main.tf` in the same pull request:

```hcl
import {
  to = module.github.github_repository.this["web"]
  id = "web"
}
```

**Taking a repo out archives it** on GitHub. It is never deleted.

## Your app on the repo

If you chose **All repositories** when you installed your app, it is on every new repo by itself. If you chose
**Only select repositories**, an owner adds each one: open
`https://github.com/organizations/<your organization>/settings/installations`, then **Configure** next to your app. If the repo
exists already, do that before you add it to `jumpstart.yaml`, or the plan can't read it.

Jumpstart looks after 10 repos at most: your infrastructure repo, and the 9 with the newest pushes. A repo beyond those gets no
upkeep pull requests until it is pushed to again.

## Workflows to copy

From the [starter](../starter/.github/workflows), if they fit the repo:

| File | For |
| --- | --- |
| `secrets.yml` | Every repo. It is the check `secrets / scan` |
| `security-fix.yml`, `security-label.yml` | A repo with a lock file, for fixes to its libraries |
| `runner-fallback.yml` | A private repo whose jobs can run on [your own machines](runners.md) |
| `deploy-api.yml` or `deploy-web.yml` | A repo that deploys a service. [Golden paths](golden-paths.md) says which |
| `release.yml`, and [`release.yaml`](../starter/release.yaml) in the repo's root | A repo that releases |
