# Sample services

The same small service in Node, Python, Go and Rust: `/healthz`, two calls
that read and write `notes` in Postgres, one migration, tests, and a
production Dockerfile. Copy the one in your language to `services/api/` and
make it yours:

```sh
cp -R samples/go services/api
```

| | Node | Python | Go | Rust |
| --- | --- | --- | --- | --- |
| Library | Fastify, pg | FastAPI, psycopg | net/http, pgx | axum, sqlx |
| Dependencies | `pnpm-lock.yaml` | `uv.lock` | `go.sum` | `Cargo.lock` |
| `dev test` runs | tsc, eslint, prettier, node --test | ruff, pytest | golangci-lint, go test -race | rustfmt, clippy, cargo test |
| Runs in AWS on | distroless Node | slim Python | distroless | distroless |

All four listen on 8080 and read `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`
and `DB_PASSWORD`, which Jumpstart sets in AWS and `.env.example` sets
locally. `migrations/` holds plain SQL files, run once each, in name order,
when the service starts.

The samples are under the same [license](https://github.com/JUMPSTART_OWNER/modules/blob/main/LICENSE)
as the rest of Jumpstart's modules.
