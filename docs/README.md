# Guides

New here? Start with [golden paths](golden-paths.md) for what you can run, or
[bringing an existing setup](existing-setup.md) if you already have accounts.

## Build and ship

| Guide | What it covers |
| --- | --- |
| [Golden paths](golden-paths.md) | Services, databases and sites you can turn on, with what each costs and needs first |
| [Web apps on Cloudflare](cloudflare-apps.md) | Where to start with a new app: cost, limits, and when to move to a bigger plan or to AWS |
| [Cloudflare sites](../starter/infra/CLOUDFLARE.md) | How static sites go live, and what to watch for |
| [Releases](releases.md) | Shipping to dev and production, rolling back, and hotfixes |
| [Dev setup](dev-setup.md) | From a fresh laptop to a first pull request |

## Access and security

| Guide | What it covers |
| --- | --- |
| [Access requests](access-requests.md) | Asking for, approving and ending temporary access |
| [What Jumpstart can reach](monitoring.md) | Every connection to your systems, and how to turn it off |
| [Your GitHub access app](github-access.md) | The one GitHub app you own, how to create it, and who can use its key |
| [SOC 2](soc2.md) | Readiness, evidence and access reviews |
| [SIEM](siem.md) | Security alerts, and what one person did |

## Run and maintain

| Guide | What it covers |
| --- | --- |
| [Bringing an existing setup](existing-setup.md) | Starting with accounts you already have, and seeing what would change first |
| [Adding a repo](repos.md) | When a repo has to be in `jumpstart.yaml`, and how to add it |
| [New releases](updates.md) | How updates to the modules and workflows reach your repo |
| [Drift](drift.md) | A nightly check for changes made by hand |
| [GitHub plans](github-plans.md) | What Free, Team and Enterprise enforce, and moving up from Free |
| [Sandbox accounts](sandbox.md) | An AWS account per engineer, with a budget and cleanup |
| [CI runners](runners.md) | Running jobs on GitHub's machines, your own, or AWS |
| [Cloudflare Tunnels](tunnels.md) | Publishing apps from your own machines |

## Reference

- [Every module](../modules/README.md), with its cost, status and what it needs first
- [Every setting and its default](../modules/config/defaults.yaml)
- [A complete `jumpstart.yaml`](../examples/acme/jumpstart.yaml)
- [Workflow reference](https://github.com/jumpstartsf/reusable-workflows/blob/main/docs/workflows.md)
