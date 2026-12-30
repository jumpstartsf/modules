# infra/

Your company's cloud, GitHub, Google and Cloudflare setup, as code. You change
`jumpstart.yaml` in a pull request, see exactly what will change, and merging applies it.

```
infra/
  jumpstart.yaml        your settings: people, access, environments, services
  foundation/           accounts, sign-in, GitHub, Cloudflare, logs and security
  envs/<env>/           what each environment runs in AWS: network, load balancer, services, databases
  services/<service>/<env>/  anything else a service needs, if you add it yourself
```

`jumpstart.yaml` is usually the only file you edit. [AGENTS.md](AGENTS.md) shows how to make common
changes, for people and for coding agents. [CLOUDFLARE.md](CLOUDFLARE.md) covers static sites: how they
go live, and what to watch for.

## Making a change

1. Edit `jumpstart.yaml` and open a pull request.
2. Read the report in the first comment: who gains or loses access, which protections come or go, and
   what will be added, changed or deleted. ⚠️ marks what an admin should read. Each changed stack's
   full plan is below it.
3. Get it approved and merge. Everything but production is applied right away, and a change to only
   people or access in minutes.
4. To change production, [cut a
   release](https://github.com/JUMPSTART_OWNER/modules/blob/main/docs/releases.md).

An apply stops if it would destroy or replace anything other than access. If that's what you want,
read the plan, then run `infra apply` by hand with `allow_destroy`.

To give someone temporary access, see
[access requests](https://github.com/JUMPSTART_OWNER/modules/blob/main/docs/access-requests.md).

## The workflows

They live in `.github/workflows/`, and the steps they run come from Jumpstart's reusable workflows.

| Workflow | What it does |
| --- | --- |
| `infra-plan` | Plans and scans every pull request that touches `infra/`, unless only Markdown files changed |
| `infra-access` | The `access / approval` check: the right people approved each access grant |
| `secrets` | The `secrets / scan` check: no secrets in any commit |
| `infra-apply` | Applies changes on merge, unless only Markdown files changed, and production's on a release |
| `infra-nightly` | Removes expired access, and opens an issue when something was changed outside the code or [isn't in it](https://github.com/JUMPSTART_OWNER/modules/blob/main/docs/drift.md) |
| `infra-access-cleanup` | Tidies up expired grants every Monday |
| `access-request` | Turns a request from the access portal into a pull request |
| `deploy-<service>` | Builds, tests and scans a service, deploys it to dev, and to production on a release |
| `release` | Checks, tags and publishes a release. Run it by hand for a [hotfix](https://github.com/JUMPSTART_OWNER/modules/blob/main/docs/releases.md#hotfixes) |
| `infra-access-review` | Opens the quarterly access review |
| `infra-evidence-export` | Collects SOC 2 evidence for an auditor |
| `sandbox-cleanup` | Deletes old resources in sandbox accounts, after a warning |
| `runner-fallback` | Moves jobs to GitHub's runners when your own machines are busy |

CI signs in to AWS without stored keys, and to GitHub through [your GitHub access
app](https://github.com/JUMPSTART_OWNER/modules/blob/main/docs/github-access.md), whose key stays in
AWS. The `github` stack sets the account IDs and region the
workflows use.

## Before your first commit

Install the hooks once per clone: `pipx install pre-commit`, then `pre-commit install` in the repo
root. They stop you committing a secret, such as a key or a password. Keep secrets in a secret store,
never in the repo. If a secret was already pushed, rotate it; deleting the commit isn't enough.

## Good to know

- CI also applies `foundation/bootstrap`, which holds its own sign-in. It stops before a change that
  would lock it out.
- Commit every stack's `.terraform.lock.hcl`.
- A stack that works in a member account needs a provider for it, as in `foundation/logs/main.tf`.
- To check out only this folder: `git clone --filter=blob:none --sparse <repo>`, then
  `git sparse-checkout set infra`.
