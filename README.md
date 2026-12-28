# Jumpstart modules

Everything a startup needs to run securely on AWS, GitHub, Google Workspace and
Cloudflare, as code. You describe your company in one file, `jumpstart.yaml`: people,
teams, environments, services. These Terraform modules turn it into accounts, sign-in,
access, networks, databases and deploys. They are the building blocks of
[Jumpstart](https://github.com/jumpstartsf).

## What you can use it for

- **Set up your cloud properly from day one.** Separate AWS accounts for dev and
  production, guardrails, audit logs, and one Google sign-in for everything.
- **Onboard and offboard people in one line.** Add someone to `jumpstart.yaml` and they get
  the right access in AWS, GitHub, Google and Cloudflare. Suspend them and it's gone.
- **Give temporary access safely.** Someone needs production for a day? They ask, the right
  team approves, and it expires by itself.
- **Ship services.** Containers on ECS with a Postgres database and Redis, static sites on
  Cloudflare Pages, and releases that put the exact image you tested into production.
- **Let your customers sign in.** Google or a code by email, with companies, roles and
  invitations, inside your own Node or Workers app and its database.
- **Get engineers productive on their first day.** A ready-made dev container, and an AWS
  sandbox of their own.
- **Prepare for SOC 2.** Grade your setup, collect evidence every night and run access
  reviews.

[modules/README.md](modules/README.md) lists every module with its monthly cost, what it needs
first, and whether it runs a real organization today.

## How it works

```yaml
# infra/jumpstart.yaml
client:
  name: Acme
  prefix: acme
  domain: acme.com

people:
  - { email: ana@acme.com, given_name: Ana, family_name: Silva, github: ana, teams: [engineers] }

services:
  api: { port: 8080, database: main }
databases:
  main: { mode: rds }
```

You change this file in a pull request, read the plan, and merging applies it. A
[complete example](examples/acme/jumpstart.yaml) and [every setting with its
default](modules/config/defaults.yaml) are in this repo.

## Getting started

[`starter/`](starter) is what goes in your own repo: `jumpstart.yaml`, the Terraform stacks,
the CI workflows, and a dev container with sample services. Jumpstart's setup guide copies it
in and fills in the blanks.

To start by yourself, get a new repo from the
[template](https://github.com/jumpstartsf/starter): press **Use this template** and follow its
README. It is `starter/` at the latest release, with the workflows off until you turn them on.

You can also use a module by itself. Each reads its settings from the `config` module:

```hcl
module "config" {
  source      = "git::https://github.com/jumpstartsf/modules.git//modules/config?ref=v1"
  config_file = "${path.root}/../../jumpstart.yaml"
}
```

## Guides

| Guide | What it covers |
| --- | --- |
| [Golden paths](docs/golden-paths.md) | Services, databases and sites you can turn on, with what each costs and needs first |
| [Dev setup](docs/dev-setup.md) | From a fresh laptop to a first pull request |
| [Bringing an existing setup](docs/existing-setup.md) | Starting with accounts you already have, and seeing what would change first |
| [Releases](docs/releases.md) | Shipping to dev and production, rolling back, and hotfixes |
| [Access requests](docs/access-requests.md) | Asking for, approving and ending temporary access |
| [GitHub plans](docs/github-plans.md) | What Free, Team and Enterprise enforce, and moving up from Free |
| [Drift](docs/drift.md) | A nightly check for changes made by hand and resources Terraform doesn't manage |
| [Sandbox accounts](docs/sandbox.md) | An AWS account per engineer, with a budget and cleanup |
| [SOC 2](docs/soc2.md) | Readiness, evidence and access reviews |
| [SIEM](docs/siem.md) | Security alerts, and what one person did |
| [Sign-in for your app](packages/auth/README.md) | Google and email sign-in, companies and roles, inside a Node or Cloudflare Workers app |
| [Cloudflare Tunnels](docs/tunnels.md) | Publishing apps from your own machines |
| [Cloudflare sites](starter/infra/CLOUDFLARE.md) | How static sites go live, and what to watch for |
| [CI runners](docs/runners.md) | Running jobs on GitHub's machines, your own, or AWS |
| [What Jumpstart can reach](docs/monitoring.md) | Monitoring and support access, and how to turn them off |

## What's in this repo

| Folder | What it holds |
| --- | --- |
| [`modules/`](modules/README.md) | The Terraform modules |
| [`catalog/`](catalog/catalog.yaml) | What every module and golden path costs and needs first. The docs' tables are written from it |
| [`starter/`](starter) | What goes in your own repo |
| [`template/`](template) | Builds the [template repo](https://github.com/jumpstartsf/starter) from `starter/`, on every release |
| [`examples/acme/`](examples/acme) | A complete `jumpstart.yaml` |
| [`packages/auth/`](packages/auth/README.md) | Sign-in for Node and TypeScript apps |
| [`images/dev/`](images/dev/README.md) | The dev container images |
| [`runners/`](runners) | CI runners for your own machines, with [Docker](runners/docker/README.md) or [virtual machines](runners/onprem/README.md) |
| [`tunnels/`](tunnels/README.md) | Scripts for machines behind a Cloudflare Tunnel |
| `tests/` | Tests that run without a cloud account |

The CI workflows are in
[reusable-workflows](https://github.com/jumpstartsf/reusable-workflows).

## Versions

Use `?ref=v1` to get fixes and new features on your next plan. Breaking changes come out as a
new major version, so they don't reach you until you choose them. To choose when you upgrade, pin a release such as
`?ref=v1.3.0`. Every version is on the
[releases page](https://github.com/jumpstartsf/modules/releases). The sign-in package goes to npm with
the same version numbers, whenever it changed.

## Contributing

Comments and docs here are for the people who use the modules: say what a thing is, what
it's for and how to use it. Run the tests in the folder you changed with
`terraform init && terraform test`.

Every module and golden path says what it costs a month and what must exist first. When you add
one, or change what it pays for or depends on, update
[`catalog/catalog.yaml`](catalog/catalog.yaml) and run `python3 catalog/build.py`, which needs
PyYAML. CI fails without it.

Title a pull request `feat:` for a new feature or
`feat!:` for a breaking change; anything else is a patch.

## License

[Elastic License 2.0](LICENSE). Jumpstart clients, and anyone else, may use,
copy and modify this code, including to run their own infrastructure. You may
not offer it to others as a hosted or managed service, or remove or work
around its license notices.
