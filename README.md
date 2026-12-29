<img src=".github/assets/logo.svg" width="56" alt="">

# Jumpstart modules

**Your AWS, GitHub, Google Workspace and Cloudflare, set up from one file.**

[![Release](https://img.shields.io/github/v/release/jumpstartsf/modules?label=release&color=2f5bd3)](https://github.com/jumpstartsf/modules/releases)
[![CI](https://github.com/jumpstartsf/modules/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/jumpstartsf/modules/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Elastic--2.0-5c6470)](LICENSE)

[Website](https://app.sundeepbath.com) · [Guides](docs/README.md) · [Modules](modules/README.md) · [Example](examples/acme/jumpstart.yaml) · [Get the starter](https://github.com/jumpstartsf/starter)

You describe your company in `jumpstart.yaml`: people, teams, services. These Terraform modules
build the accounts, sign-in, access, networks, databases and deploys behind it, the way large
companies do it.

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

Change it in a pull request, read the plan, and merge to apply it.

## What you get

- **A secure cloud from day one.** Separate dev and production accounts, guardrails and audit logs.
- **One sign-in.** Your team uses Google for AWS, Cloudflare and internal tools.
- **One-line onboarding.** Add someone to the file and they have the right access. Suspend them and it's gone.
- **Day-one dev setup.** A ready-made dev container, the same for everyone and for CI.
- **SOC 2 readiness.** Your setup graded, with evidence collected every night.
- **Access that ends by itself.** Production for a day, approved by the right team. *Early access*
- **A path to production.** Web apps, containers, Postgres and Redis, released exactly as tested. *Early access*

[Every module](modules/README.md), with its monthly cost, what it needs first, and whether a real
organization runs on it today.

## Get started

| You want to | Start here |
| --- | --- |
| Have it set up with you | [Talk to us](https://app.sundeepbath.com/#talk) |
| Set it up yourself | [Use the starter template](https://github.com/jumpstartsf/starter) |
| Bring accounts you already have | [Bringing an existing setup](docs/existing-setup.md) |
| Use one module | [Using a module](modules/README.md#using-one) |

## Documentation

- [Golden paths](docs/golden-paths.md): services, databases and sites you can turn on, and what each costs
- [Dev setup](docs/dev-setup.md): from a fresh laptop to a first pull request
- [Releases](docs/releases.md): ship to dev and production, roll back, and hotfix
- [What Jumpstart can reach](docs/monitoring.md): every connection, and how to turn it off
- [All guides](docs/README.md)

The CI/CD that goes with these modules is in
[reusable-workflows](https://github.com/jumpstartsf/reusable-workflows).

## Versions

Pin an exact release, such as `?ref=v1.42.1`. A release never changes, so nothing new runs in your
accounts until you merge it. `?ref=v1` takes every new release by itself. Breaking changes ship as
a new major version, and you choose when to move. [How updates reach you](docs/updates.md).

## Contributing and support

- **Found a bug, or have an idea?** [Open an issue](https://github.com/jumpstartsf/modules/issues/new/choose).
- **Found a vulnerability?** [Report it privately](SECURITY.md).
- **Changing the code?** Read [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[Elastic License 2.0](LICENSE). Use, copy and change this code, including to run your own
infrastructure. You may not offer it to others as a hosted or managed service, or remove or work
around its license notices.
