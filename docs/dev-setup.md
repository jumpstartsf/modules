# Dev setup

Go from a fresh laptop to a green pull request on your first day. Install Docker
and an editor. Everything else comes in a container that the repo describes:
tools, Git hooks, env vars, a database and a coding agent. CI runs the same
commands in the same container, so what passes for you passes there.

It runs on your own machine and costs nothing. Docker Desktop is
free for companies under 250 people and $10 million in revenue
([Docker's terms](https://www.docker.com/pricing/faq/)); above either, it
needs a plan.

## First day

1. Clone the repo. On Windows, clone it
   [inside WSL](https://learn.microsoft.com/windows/wsl/install): files on the
   Windows side are slow in a container.
2. Open it in VS Code and choose **Reopen in Container** (the
   [Dev Containers](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers)
   extension). Without VS Code:

   ```sh
   docker compose -f .devcontainer/compose.yaml up --detach --build
   docker compose -f .devcontainer/compose.yaml exec dev bash
   bash .devcontainer/setup.sh   # the first time
   ```

3. `dev login`, then `dev up`.

| Command | What it does |
| --- | --- |
| `dev up [service]` | Starts a service from your code, and again on each change. http://localhost:8080 |
| `dev test [service]` | Linters and tests, in a database of their own |
| `dev hooks` | Every Git hook on the whole repo |
| `dev install [service]` | Dependencies, from the lock files |
| `dev env` | Which env vars are set, by name only |
| `dev login` | Signs in to GitHub and AWS, each in your browser |
| `dev doctor` | What is broken, and how to fix it |

## What is in the repo

All of it is yours to change.

| File | What it does |
| --- | --- |
| `.devcontainer/Dockerfile` | Starts from Jumpstart's image for the main language. Add a second language, system packages or another coding agent below |
| `.devcontainer/compose.yaml` | The dev container, Postgres beside it, and Redis when uncommented |
| `.devcontainer/devcontainer.json` | Opens the repo in the container, for VS Code and editors that read the format |
| `.devcontainer/setup.sh` | Runs once: installs every hook in `.pre-commit-config.yaml` and each service's dependencies |
| `.devcontainer/profile.sh` | Loads the env vars into every terminal. Add aliases here |
| `.devcontainer/bin/dev` | The commands above |
| `.env.example` | Shared env vars, safe to publish. `.env` holds a person's own and wins |
| `services/<name>/` | A service: code, lock file, tests, migrations and its production Dockerfile |

`starter/samples/` has the same small service in Node, Python, Go and Rust to
start from, and a [web app for Cloudflare](cloudflare-apps.md), which needs no
Dockerfile.

## Your own app

This setup runs services in `services/`. If your app lives somewhere else or in a
repo of its own, let a coding agent write a dev container for it:
[paste this prompt](https://github.com/jumpstartsf/reusable-workflows/tree/v1/skills#give-your-app-a-dev-container)
into Claude Code in the app's repo. It reads your code and CI, tests the result
on a fresh clone and opens a pull request for you to review. What it writes is
yours and doesn't use the images below. It hasn't been tried with private
packages yet.

## The images

`ghcr.io/jumpstartsf/dev`, with a tag per language: `1-node`, `1-python`,
`1-go`, `1-rust`, and `1` for none. They are public, small (Debian slim), and
have no `sudo`, `curl` or SSH client. They are rebuilt every Monday, and on
any day a High or Critical vulnerability in one gets a fix, so rebuilding the
container brings the patches. [images/dev](../images/dev/README.md) says what
each holds.

## Signing in

Run `dev login`. There is nothing to set up: every AWS account and role you hold
becomes a profile. The default one is your own [sandbox account](sandbox.md), or
the dev account if you have none, so you don't reach production by accident.

The sign-ins are short sessions in the container's home folder, a Docker
volume. Nothing is mounted from the laptop, and no key is stored in the repo.

## Hooks

Setup installs every hook in `.pre-commit-config.yaml`, for every moment Git
can run one. It ships two: gitleaks, which refuses a commit with a secret in
it, and `terraform fmt`. The hooks belong to the clone, so commit from the
container's terminal or the editor attached to it.

## The coding agent

Claude Code is installed, and each engineer signs in with their own account.
Codex and GitHub Copilot are a line each in `.devcontainer/Dockerfile`, ready
to uncomment. All of them read `AGENTS.md`.

## Redis

Off until you turn it on, in either place:

- **On the laptop:** uncomment `cache` in `.devcontainer/compose.yaml` and
  `REDIS_URL` in `.env.example`.
- **In AWS:** in `infra/jumpstart.yaml`,

  ```yaml
  services:
    api: { database: main, cache: main }
  caches:
    main: {}
  ```

The service reads one variable, `REDIS_URL`, in both. In AWS it carries a
password and turns on TLS, and comes from Secrets Manager. Both run Valkey,
the open-source continuation of Redis, which ordinary Redis clients work with.

| | Dev | Protected environments |
| --- | --- | --- |
| Nodes (`copies`) | 1 | 2, in separate zones, with automatic failover |
| Daily snapshots | none | 7 days, and one before it is deleted |
| [Cost](../modules/aws-redis/README.md), `cache.t4g.micro` in us-west-2 | about $10 a month | about $20 a month |

A full cache refuses new data (`eviction: noeviction`), because dropping it
would lose queued jobs. If you only cache, set `eviction: allkeys-lru`. An alarm
warns at 80% where the scale has alarms.

To change the password, raise the module's `password_version` by one, apply,
and redeploy the services that use it. The old password works until you raise
it again.

[The environment's stack](golden-paths.md#an-environments-stack) builds it once it is
listed, like Postgres. The module is tested, but hasn't run in a real account yet.

## CI

`deploy-api.yml` runs `dev test` and `dev hooks` in the dev container on a
pull request that touches the service, then builds the production image, starts
it beside a database and scans it.

It deploys to an environment only once `infra/jumpstart.yaml` lists the service
there, so a sample can sit on `main` before then. Add the service there first and
let `infra apply` finish: it builds [what the deploy
needs](golden-paths.md#an-environments-stack).

An app on Cloudflare has `deploy-web.yml` instead. It installs, checks and tests
the app without the dev container, and scans the packages it ships.

- **On a pull request,** the scan fails only on a High or Critical
  vulnerability the pull request adds. One that `main` already has is a
  warning.
- **On `main`,** a High or Critical that a change added stops the deploy. One
  published later is a warning for 2 days (Critical) or 7 days (High) first, so
  it doesn't stop work the day it appears.
- **System packages come from the base image.** When a build of `main` finds one with a
  fix, it builds again without the layer cache. If the image still needs the fix, the same
  run works out a change to your Dockerfile and tries it, and Jumpstart opens that as a
  pull request. If you haven't merged it when the days run out, the build installs the
  fixed package itself, warns, and lists it in the run's summary, so work doesn't stop. To
  never have the build patch an image, pass `patch_system_packages: never` to
  `container-build`. You still get the pull request.
- **Libraries come as a pull request too.** A build of `main` that finds a new one works
  out the update right away, and `security-fix.yml` looks at every lock file on `main`
  every 6 hours.
- **These pull requests open within 5 minutes,** labeled `High Priority` and `Security`,
  and are an alert in the app until you merge them. Jumpstart opens none when an open
  one already fixes the same vulnerabilities in that file, whoever opened it. What no
  change fixes is an alert too. This needs
  [`jumpstart.open_pull_requests`](github-access.md#jumpstarts-pull-requests), or the
  [Jumpstart-sf Write app](monitoring.md#jumpstart-sf-write-optional) on the repo.
  Without either, the run's summary lists the changes.
- **Every day,** `image-rescan.yml` looks for new ones in each image that `main` hasn't built
  in the last 24 hours. It rebuilds `main`
  when a system package has the fix, and fails with the library's name when a
  lock file needs changing.

As a second source, Dependabot security updates are on in every repo made after `org_settings` in
`jumpstart.yaml` first applied. In an older repo, turn on **Dependabot security
updates** under Settings > Advanced Security.
