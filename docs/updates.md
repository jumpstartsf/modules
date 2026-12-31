# New releases of Jumpstart's code

Your repo runs two things of ours: the Terraform [modules](https://github.com/jumpstartsf/modules)
and the CI [workflows](https://github.com/jumpstartsf/reusable-workflows). Each file names an exact
release of them, and a release never changes. So nothing new runs in your accounts until you merge it.

## Managed upkeep

With `jumpstart.open_pull_requests: true`, Jumpstart opens the pull requests that move you forward, [through
your GitHub access app](github-access.md#jumpstart):

| | When | Takes | Labels |
| --- | --- | --- | --- |
| **Weekly update** | Monday, 09:00 UTC | The newest releases that are at least a day old | None |
| **Security fix** | Within the hour | The release that fixes a vulnerability in our code | `High Priority`, `Security` |

- **One pull request for both** the modules and the workflows. If last week's is still open, it is
  brought up to date instead.
- **You see what changes.** It lists what's new, and in your infrastructure repo the plan is in the comments.
- **Dev goes first.** With [releases](releases.md) on, merging applies it to dev, and production
  follows with your next release.
- **A security fix replaces the weekly one**, and is an alert in the app until you merge it.
- **It never moves you to a new major version** (`v2`), where something you use may work differently.
- **Need changes of your own?** Push to its branch. Jumpstart then leaves it to you. If you close it,
  it comes back only with a newer release.

Fixes for vulnerabilities in your own libraries and container images come as separate pull requests,
within minutes of the build that finds one. [Dev setup](dev-setup.md#ci) explains those.

It covers the repos your app is installed on, up to 10. They [don't have to be in
`jumpstart.yaml`](repos.md).

A repo on `v1`, which takes every new release by itself, gets the exact release with its first update.

## By yourself

Change every `?ref=v...` in `infra/**/*.tf` to a newer
[modules release](https://github.com/jumpstartsf/modules/releases), or a newer
[github-access-app release](https://github.com/jumpstartsf/github-access-app/releases) in
`foundation/github-access`, and every
`jumpstartsf/reusable-workflows/...@v...` in `.github/workflows` to a newer
[workflows release](https://github.com/jumpstartsf/reusable-workflows/releases). Keep all of one kind on
the same release. Or let Dependabot do it: in `.github/dependabot.yml`, delete the two lines that ignore
`jumpstartsf/*`, and add the `terraform` ecosystem for `infra/`.

Name a release, not a commit. GitHub also finds the commits of anyone's fork under our repo's name, so
the [AWS roles that CI plans with](existing-setup.md#good-to-know) don't accept a workflow at a commit.
