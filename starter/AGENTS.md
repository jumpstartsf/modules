# Agent guide

Read this before you change app code. For anything under `infra/`, read
`infra/AGENTS.md` as well. For an app on Cloudflare Workers (a folder with
`wrangler.jsonc`), read "Apps on Cloudflare" below. For a static site on
Cloudflare, read `infra/CLOUDFLARE.md`: a merge to `main` puts it live, with no
release step.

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
  `migrations/` and production `Dockerfile` (`wrangler.jsonc` on Cloudflare). It listens on 8080, and `/healthz`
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

## Apps on Cloudflare

An app with `wrangler.jsonc` runs on Cloudflare Workers with a D1 (SQLite)
database. Jumpstart's `docs/cloudflare-apps.md` has its limits.

- It has 128 MB of memory, and 10 ms of CPU a request on the Free plan. No
  local files, no program that keeps running, and only libraries that work on
  Workers.
- D1 runs one query at a time and bills every row read. Add an index for each
  column you filter or sort by, and a `LIMIT` to every list. Pass values with
  `.bind()`, never in the SQL text. Use `DB.batch()` where statements belong
  together: there is no `BEGIN`.
- Never add `routes`, a real name or the database's ID to `wrangler.jsonc`: the
  deploy fills them in. Never run `wrangler deploy` or `--remote` yourself.
- A setting goes in `vars`, with `env.dev` and `env.prod` where it differs. A
  secret goes in `.dev.vars` on your machine; a person sets the real one.
- What the app imports goes in `dependencies`, because the scan covers only those.
- Customer sign-in isn't part of this. Ask a person which library or service to
  use; never write password handling yourself.
- If a request needs more than this allows, say so and point to "When to move
  up" in that guide. Don't work around a limit.
