# CI runners

Every job in Jumpstart's reusable workflows has a class, and
`ci.runners` in `infra/jumpstart.yaml` says where each class runs. The
`foundation/github` stack writes the answer to the `JUMPSTART_RUNNERS`
variable on every managed repo (your own machines have [a second
one](#when-none-of-your-machines-is-free)). With nothing set, every job runs on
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

## When none of your machines is free

A waiting job is offered to every machine in its pool at once, and the first
free one takes it. GitHub has no fallback of its own: with every machine off
or busy, a job waits a day and then fails. So your machines' labels are in a
second variable, `JUMPSTART_RUNNERS_FIRST_TRY`, which only a run's first
attempt reads, and:

1. Jumpstart's monitoring API looks every minute for jobs in your private
   repos that have waited 5 minutes for your machines.
2. It sends that repo a `jumpstart-runner-fallback` event, which starts
   `.github/workflows/runner-fallback.yml` (in the starter).
3. That workflow cancels the run and runs the cancelled jobs again on GitHub's
   runners. Jobs that already passed aren't repeated. A run that still has a
   job going is left until that job ends.

Running a job again by hand also uses GitHub's runners. Every repo whose jobs
can run on your machines needs `runner-fallback.yml`, and the Jumpstart-sf app
installed. Without them (a `self-managed` client, for one) jobs wait for a
machine; cancel the run and choose **Re-run failed jobs** to move it yourself.

A repo's own workflow picks its runner like this:

```yaml
runs-on: ${{ fromJSON(github.run_attempt == 1 && vars.JUMPSTART_RUNNERS_FIRST_TRY || vars.JUMPSTART_RUNNERS || '{}').check || 'ubuntu-24.04' }}
```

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
