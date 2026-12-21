# CI runners

Every job in Jumpstart's reusable workflows has a class, and
`ci.runners` in `infra/jumpstart.yaml` says where each class runs. The
`foundation/github` stack writes the answer to the `JUMPSTART_RUNNERS`
variable on every managed repo. With nothing set, every job runs on
GitHub-hosted runners, as before.

| Class | Jobs | Needs |
| --- | --- | --- |
| `light` | access checks, reports, release tagging, and `check`'s jobs unless `check` has its own label | a few minutes, no Docker |
| `check` | secret scan, the stack list | as `light`; holds no credentials |
| `terraform` | applies, and `plan`'s jobs unless `plan` has its own label | up to an hour, holds state locks and write access |
| `plan` | plans, module tests | no Docker; read-only access, no locks |
| `docker` | image and IaC scans, ECS deploys | Docker |
| `build` | container builds and tests | Docker, more CPU |

A public repo never gets an on-prem label: anyone can open a pull request
there, and GitHub-hosted runners are free for public repos.

## Packages

```yaml
ci:
  runners:
    package: github   # github | github-onprem | hybrid
```

- **`github`** (default): everything on GitHub-hosted runners.
- **`github-onprem`**: classes you map under `onprem.classes` run on your own
  machines through Orchard ([runners/onprem](../runners/onprem/README.md)),
  once `onprem.connected` is true; the rest stay on GitHub. For Linux
  jobs on machines that have Docker (Windows, Mac or Linux, one or several),
  use a `runtime: docker` pool instead of Orchard
  ([runners/docker](../runners/docker/README.md)). Jobs that need macOS
  itself need Orchard.
- **`hybrid`**: adds a `shared-ci` AWS account with a CodeBuild Lambda
  project (`aws-shared-ci-light-cb`, arm64, 1 GB) for the `light` class at
  about $0.0006 a minute, a tenth of GitHub's Linux rate. Docker jobs stay
  on GitHub, and on-prem classes still apply.

Lambda can't run Docker, has a 15-minute hard limit and lets a cancelled
job run to that limit, so only `light` goes there. Terraform never runs on
Lambda.

`classes` overrides any class with a runner label of your own:
`classes: { build: ubuntu-latest-8-core }`.

## Turning on CodeBuild (hybrid)

1. Set `package: hybrid` and apply `foundation/aws-org` (creates `shared-ci`),
   then `foundation/ci-runners`. It creates a CodeConnections connection
   that starts **pending**.
2. Open `connection_console_url` from the stack's outputs, signed in to
   `shared-ci`, choose **Update pending connection**, and install or pick the
   AWS Connector for GitHub app on your org. Give it only the repos in
   `github.repos`.
3. Set `ci.runners.codebuild.connected: true` and apply again. That adds the
   org webhook for queued jobs and sets the `light` label on every repo.

CodeBuild gets no AWS rights beyond its own logs: jobs still sign in to
each account with GitHub OIDC, as on GitHub-hosted runners.
