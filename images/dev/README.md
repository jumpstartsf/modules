# Dev images

Ready-made base images for a [dev container](https://containers.dev). They hold Git, secret scanning,
Terraform, the GitHub and AWS command lines and your language's tools, so everyone on the team, and
CI, works with the same setup. Public, small, and for both Intel and Arm.

| Tag | What it holds |
| --- | --- |
| `ghcr.io/jumpstartsf/dev:1` | Git, the hook runner (prek), gitleaks, Terraform, the GitHub and AWS CLIs, `jumpstart-login` and `jumpstart-doctor` |
| `ghcr.io/jumpstartsf/dev:1-node` | and Node 26, npm, pnpm |
| `ghcr.io/jumpstartsf/dev:1-python` | and Python 3.14, uv |
| `ghcr.io/jumpstartsf/dev:1-go` | and Go 1.27, golangci-lint, gcc |
| `ghcr.io/jumpstartsf/dev:1-rust` | and stable Rust with clippy, rustfmt and rust-analyzer, gcc, OpenSSL headers |

These tags move, so rebuilding your container brings updates and security fixes. To pin one, use its
dated tag, such as `1-node-20270104-12`, which never moves. A change that would break your Dockerfile
starts `2`.

## Using one

```dockerfile
FROM ghcr.io/jumpstartsf/dev:1-go
# A second language is one line. Its folder is already on the PATH.
COPY --from=ghcr.io/jumpstartsf/dev:1-node /opt/node /opt/node
# The coding agent, then any system packages you need.
RUN apt-get update && apt-get install -y --no-install-recommends claude-code
```

- With Go or Rust and another language, start from Go or Rust, because their C compiler can't be
  copied.
- uv, Go and rustup fetch the version your repo asks for by themselves. Python comes without pip; use
  uv.
- You work as `dev` (uid 1000), with the repo at `/workspace`. There is no `sudo`: add system packages
  in the Dockerfile.
- `jumpstart-login` signs in to GitHub and AWS, and `jumpstart-doctor` finds what is broken.

[Dev setup](../../docs/dev-setup.md) describes the whole environment.

## Changing one

`images/dev/build.sh node` builds, tests and scans one image on your machine.
`images/dev/test-starter.sh node` then tries it on a repo made from `starter/`, as an engineer would.
CI does both for every image on each pull request, publishes from `main`, and rebuilds every Monday and
whenever a High or Critical vulnerability gets a fix.

- Keep the base small: a tool belongs there only if every project needs it.
- `tools/*/go.mod` and `TERRAFORM_VERSION` hold the versions of the tools compiled here. Keep Terraform's
  the same as CI's.
- A vulnerability whose fix hasn't shipped upstream goes in `trivyignore.yaml`, with a reason and an end
  date.
