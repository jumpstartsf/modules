# Your GitHub access app

Terraform, releases and access requests all need to change something in GitHub. They do it through one
GitHub app that you own. Its private key is in AWS KMS in your management account, where nobody can
copy it, and no GitHub key is stored in GitHub.

Small functions in front of the key give each job only its part:

| Function | Who may call it | What it does |
| --- | --- | --- |
| `read_settings` | Terraform's plan role | Gives a read-only token, for an hour |
| `change_settings` | Terraform's apply role, on `main` | Gives a token that changes your organization's settings, for an hour |
| `open_pull_request` | Jobs in the `access` environment, and [Jumpstart if you let it](#jumpstarts-pull-requests) | Opens a pull request. Gives no token and can't merge |
| `manage_runners` | [Your own machines that run CI jobs](runners.md), each with its own certificate | Gives a token that adds and removes runners, for an hour |
| `tag_release` | Jobs in the `release` environment | Tags a commit of `main`, or an approved hotfix. Gives no token |

The code is public: [github-access-app](https://github.com/jumpstartsf/github-access-app). It costs $1 a month, for the key.

## Creating the app

The [starter](../starter/infra/foundation/github-access/main.tf) has it as `foundation/github-access`, and
the setup guide applies it for you. By hand:

1. **Apply `foundation/github-access`** after `foundation/bootstrap`. Its `setup_url` output is a page in your
   own AWS account.
2. **Open that page** as an owner of your GitHub organization. Click **Continue on GitHub**, **Create GitHub
   App** and **Install**, and choose **All repositories**, because Terraform manages them all.
3. **Apply it again.** That removes the page, and the `github` stack finds the app from here on.

The page is public until step 3, and works for one app only. [How it is kept safe, and what to do when a setup
stops halfway](https://github.com/jumpstartsf/github-access-app/blob/main/docs/setup-page.md). If you don't want a public page, set `setup_page = false` in
the stack's `module "access"` and [make the app by hand](https://github.com/jumpstartsf/github-access-app#by-hand).

## On GitHub Free

Private repos have no environments there, so any workflow run on `main` may call `open_pull_request` and
`tag_release`. Pass `environment: ""` in `release.yml` and the access workflows.

## Jumpstart's pull requests

[Managed upkeep](updates.md) opens its pull requests through your app too, once you let it:

```yaml
jumpstart:
  open_pull_requests: true   # needs monitoring
```

That lets one role in Jumpstart's account call `open_pull_request`, with your external ID, and nothing else. It
never gets a token or your key, and it can't merge. Set it to `false` and the access is gone on the next apply.

## Other apps you may still see

The goal is one app: this one. One other is still needed for now, and only with monitoring by Jumpstart:
[Jumpstart-sf](monitoring.md#the-jumpstart-github-app), which you install. Its work is moving into your app, and
then it goes away.

## When something goes wrong

- **A plan or apply says it got no GitHub token.** The message above it says why. Most often the app was
  uninstalled, or lost a permission.
- **Nothing changed, but it stopped working.** Each function is checked every hour, and
  `aws-mgmt-github-access-<function>-errors-alarm` goes off when the check fails.
- **Replacing the key**, or a key you think leaked: [the steps](https://github.com/jumpstartsf/github-access-app#when-something-goes-wrong).
- **GitHub is down for CI and you have to change it by hand.** Sign in to the management account, and give the
  `github` stack a token of an organization owner in `GITHUB_TOKEN`.

## Moving an older setup

Setups from before this have up to four apps, with keys in GitHub: one for applies, a read-only one for plans, one
that releases and one that opens access pull requests. They keep working. To change over:

1. In one pull request, copy `foundation/github-access` from the starter and fill in its `backend.hcl`. In
   `foundation/github/main.tf`, take over the starter's `release_app_id` and the state it reads. Merge it.
2. [Create the app](#creating-the-app) with the page. The next apply removes the page.
3. In a second pull request, remove `app_auth {}` from `foundation/github/main.tf`, copy the starter's workflows
   (or add `github_access: aws-mgmt-github-access` to each and drop the GitHub App secrets), and remove
   `github.release_app_id`. Merge it once its plan is green.
4. When an apply, a nightly run and a release have worked, delete the old apps and their secrets.
5. Where Jumpstart-sf Write is installed, set `jumpstart.open_pull_requests: true` and uninstall it. Jumpstart no
   longer uses it.
6. With runners on your own machines, [move them too](../runners/docker/README.md#moving-from-a-github-app-for-runners).
   Your app first needs the organization permission **Self-hosted runners**, read and write: add it in the app's settings,
   and accept it on the installation.
