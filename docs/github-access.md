# Your GitHub access app

Terraform, releases and access requests all need to change something in GitHub. They do it through one
GitHub app that you own. Its private key is in AWS KMS in your management account, where nobody can
copy it, and no GitHub key is stored in GitHub.

Small functions in front of the key give each job only its part:

| Function | Who may call it | What it does |
| --- | --- | --- |
| `read_settings` | Terraform's plan role | Gives a read-only token, for an hour |
| `change_settings` | Terraform's apply role, on `main` | Gives a token that changes your organization's settings, for an hour |
| `open_pull_request` | Jobs in the `access` environment, and [Jumpstart if you let it](#jumpstart) | Opens a pull request. Gives no token and can't merge |
| `read_activity` | [Jumpstart, if you let it](#jumpstart) | Gives a read-only token for runs, pull requests, code, runners and billing, for an hour |
| `move_waiting_jobs` | Jumpstart, with `read_activity` | Moves a CI job that waits for your machines to GitHub's runners. Gives no token |
| `add_runner` | [Your own machines that run CI jobs](runners.md), each with its own certificate | Adds a runner for one job to the machine that asks, for its pools' labels only, and removes it. Its only token lists runners |
| `request_access` | The [access portal](access-requests.md), with its own certificate | Files a request for access as an issue, and reads `jumpstart.yaml` and the requests so far. Gives no token and no access |
| `read_security`, `set_webhook` | The [SIEM](siem.md), when you turn it on | The first gives a token that reads who is in your organization, its apps and its branch rules, for an hour. The second sends it your app's webhook. No code |
| `tag_release` | Jobs in the `release` environment | Tags a commit of `main`, or an approved hotfix. Gives no token |

The code is public: [github-access-app](https://github.com/jumpstartsf/github-access-app). It costs $1 a month
for the key, and up to $0.40 for the alarm on changes made by hand.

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

## Jumpstart

Jumpstart has no GitHub app for you to install. It uses yours, as far as you let it:

```yaml
jumpstart:
  read_github: true          # both need monitoring
  open_pull_requests: true   # turns on read_github too
```

- **`read_github`** gives it a token that can only read: workflow runs, pull requests, code, your runners and what
  GitHub bills. A token lasts an hour. Jumpstart may also ask for a CI job that waits too long for your machines to
  [move to GitHub's runners](runners.md#when-none-of-your-machines-is-free).
- **`open_pull_requests`** lets [managed upkeep](updates.md) open its pull requests. Your app opens them, so Jumpstart
  gets no token for it, and can't merge.

Each lets one role in Jumpstart's account call those functions, with your external ID, and nothing else. It never
gets your key. Set one to `false` and that access is gone on the next apply. `read_github` works for every repo your app is
installed on, and so does upkeep. [Adding a repo](repos.md) says when a new one also has to be in `jumpstart.yaml`.

## When something goes wrong

- **A plan or apply says it got no GitHub token.** The message above it says why. Most often the app was
  uninstalled, or lost a permission.
- **Nothing changed, but it stopped working.** Each function is checked every hour, and
  `aws-mgmt-github-access-<function>-errors-alarm` goes off when the check fails.
- **`aws-mgmt-github-access-changed-by-hand-alarm` went off.** Someone changed the functions, the key or their roles
  without Terraform. The log `/aws/events/aws-mgmt-github-access-changes` in the management account says who and what. If nobody
  on your team did it, [stop the app](https://github.com/jumpstartsf/github-access-app/blob/main/docs/looking-after-it.md#stop-everything)
  first. If your stack is older than this alarm, add `deployers = [module.config.ci.apply_role]` to its `module "access"`.
- **Replacing the key**, or a key you think leaked: [the steps](https://github.com/jumpstartsf/github-access-app/blob/main/docs/looking-after-it.md#replace-the-key).
- **You want to know who asked for a token.** Every call is in your CloudTrail logs: the time, the function, and the role and
  job that called it. They are in the `aws-security-archive-logs-` bucket of the account that keeps your logs, under `CloudTrail`.
  Look for `eventName` `Invoke` in the management account.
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
5. Where one of Jumpstart's own apps is installed (Jumpstart-sf, Jumpstart-sf Write), set
   [`jumpstart.read_github` or `open_pull_requests`](#jumpstart) and give your app the permissions they need:
   repository **Deployments**, read and write, and organization **Self-hosted runners**, read. After the apply,
   uninstall Jumpstart's.
6. With runners on your own machines, [move them too](../runners/docker/README.md#moving-from-a-github-app-for-runners).
   Your app first needs the organization permission **Self-hosted runners**, read and write: add it in the app's settings,
   and accept it on the installation.
