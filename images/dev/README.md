# Dev images

What a client's `.devcontainer/Dockerfile` starts from. Public, for Intel and
Arm, with nothing in them that is private to anyone.

| Tag | What it holds |
| --- | --- |
| `ghcr.io/jumpstartsf/dev:1` | Git, the hook runner (prek), gitleaks, Terraform, the GitHub and AWS CLIs, `jumpstart-login` and `jumpstart-doctor` |
| `ghcr.io/jumpstartsf/dev:1-node` | and Node 26, npm, pnpm |
| `ghcr.io/jumpstartsf/dev:1-python` | and Python 3.14, uv |
| `ghcr.io/jumpstartsf/dev:1-go` | and Go 1.27, golangci-lint, gcc |
| `ghcr.io/jumpstartsf/dev:1-rust` | and stable Rust with clippy, rustfmt and rust-analyzer, gcc, OpenSSL headers |

The tags move: a client gets updates on its next rebuild. Each build also has
a tag that never moves (`1-node-20270104-12`), to pin or go back to. A change
that would break a client's Dockerfile starts `2`.

## Using one

```dockerfile
FROM ghcr.io/jumpstartsf/dev:1-go
# A second language is one line. Its folder is already on the PATH.
COPY --from=ghcr.io/jumpstartsf/dev:1-node /opt/node /opt/node
# The coding agent, then any system packages you need.
RUN apt-get update && apt-get install -y --no-install-recommends claude-code
```

With Go or Rust and another language, start from Go or Rust: their C compiler
is a system package and can't be copied. uv, Go and rustup fetch the version a
repo asks for by themselves.

Engineers work as `dev` (uid 1000). There is no `sudo`: a new system package
goes in the Dockerfile. The repo is mounted at `/workspace`.

`jumpstart-login` signs in to GitHub and AWS, and `jumpstart-doctor` finds what
is broken. They are here, not in the client's repo, so a fix reaches everyone
on their next rebuild. [docs/dev-setup.md](../../docs/dev-setup.md) describes
the whole setup.

## Changing one

`images/dev/build.sh node` builds, tests and scans one image on your machine.
`images/dev/test-starter.sh node` then makes a client's repo from `starter/`
and uses it as an engineer would: opens it, tests, commits, runs the service,
changes it, and builds the image for AWS.
`.github/workflows/dev-images.yml` does it for all of them on every pull
request, publishes from `main`, and scans what is published every day. It
rebuilds when a High or Critical vulnerability gets a fix, and every Monday.

- Keep the base small. A tool belongs there only if every client needs it.
- gitleaks, Terraform and golangci-lint are compiled in the Dockerfile, so a
  fix in Go reaches them on the next rebuild instead of on their next release.
  `tools/*/go.mod` and `TERRAFORM_VERSION` hold their versions; Terraform's is
  the one CI runs.
- Python comes without pip, because uv installs packages.
- A fixable High or Critical that upstream hasn't shipped yet goes in
  `trivyignore.yaml` with a reason and an end date.
