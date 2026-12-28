# Agent guide

Read this before you change app code. For anything under `infra/`, read
`infra/AGENTS.md` as well. For a static site on Cloudflare, read
`infra/CLOUDFLARE.md`: a merge to `main` puts it live, with no release step.

## Commands

You are in the dev container, as `dev`, with the repo at `/workspace`. Use the
same commands as the engineers:

- `dev up [service]` starts a service from local code on port 8080 and starts
  it again on each change. It keeps running: start it in the background.
- `dev test [service]` runs its linters and tests, against a database of
  their own. Run it before you say a change works.
- `dev hooks` runs the Git hooks. CI runs `dev test` and `dev hooks` in this
  same container.
- `dev doctor` says what is broken in the environment.

## Rules

- A service is a folder under `services/`, with its own lock file, tests,
  `migrations/` and production `Dockerfile`. It listens on 8080, and `/healthz`
  must not depend on the database.
- A new setting is an environment variable. Add it to `.env.example` with a
  value that is safe to publish, and never a secret. `.env` is a person's own:
  don't read or change it.
- Never edit a migration that is on `main`. Add the next number. The old
  version of the service still runs while the new one starts, so a migration
  must work for both: add first, remove in a later release.
- Add dependencies with the language's own tool, so the lock file follows.
- There is no `sudo`. A missing system package goes in
  `.devcontainer/Dockerfile`; say that the container needs a rebuild.
- Work on a branch and open a pull request. Its title becomes the commit on
  `main`. Never skip a hook with `--no-verify`.
