# Contributing

Bug reports and pull requests are welcome. For a larger change, open an issue first so we can agree
on the approach. Never put a vulnerability in an issue: [report it privately](SECURITY.md).

## What's in this repo

| Folder | What it holds |
| --- | --- |
| [`modules/`](modules/README.md) | The Terraform modules |
| [`docs/`](docs/README.md) | The guides |
| [`catalog/`](catalog/catalog.yaml) | What every module and golden path costs and needs first. The docs' tables are written from it |
| [`starter/`](starter) | What goes in a company's own repo |
| [`template/`](template) | Builds the [starter template](https://github.com/jumpstartsf/starter) from `starter/`. Jumpstart publishes the newest release every night |
| [`examples/acme/`](examples/acme) | A complete `jumpstart.yaml` |
| [`images/dev/`](images/dev/README.md) | The dev container images |
| [`runners/`](runners) | CI runners for your own machines, with [Docker](runners/docker/README.md) or [virtual machines](runners/onprem/README.md) |
| [`tunnels/`](tunnels/README.md) | Scripts for machines behind a Cloudflare Tunnel |
| `tests/` | Tests that run without a cloud account |

## Making a change

1. **Test it.** Run `terraform init && terraform test` in the folder you changed. No cloud account
   is needed.
2. **Update the catalog.** Every module and golden path says what it costs a month and what must
   exist first. If you add one, or change what it pays for or depends on, edit
   [`catalog/catalog.yaml`](catalog/catalog.yaml) and run `python3 catalog/build.py`, which needs
   PyYAML. CI fails without it.
3. **Update the docs.** Comments and docs are for the people who use the modules: say what a thing
   is, what it's for and how to use it.
4. **Title the pull request** for the release it makes: `feat:` for a new feature, `feat!:` for a
   breaking change, and anything else for a patch. Every merge is released.
