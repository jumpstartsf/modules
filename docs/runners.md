# CI runners

Choose where your GitHub Actions jobs run: GitHub's machines, your own, or AWS.
Everything starts on GitHub's, with nothing to set up. Move jobs when you want to
save CI minutes, need more power, or need a Mac.

| `package` | Where jobs run | Good for |
| --- | --- | --- |
| `github` (default) | GitHub's runners | Starting out. Nothing to look after |
| `github-onprem` | The jobs you choose run on your own machines, the rest on GitHub's | Using a spare PC, Mac or server; macOS builds |
| `hybrid` | Small jobs run on AWS CodeBuild, the rest on GitHub's or your own machines | Many small jobs: about $0.0006 a minute, a tenth of GitHub's Linux rate |

```yaml
ci:
  runners:
    package: github   # github | github-onprem | hybrid
```

## Job classes

Every job in Jumpstart's workflows has a class, and you choose where each class runs.

| Class | Jobs | Needs |
| --- | --- | --- |
| `light` | access checks, reports without Google sign-in | a few minutes, no Docker |
| `check` | secret scan, the stack list | as `light`; holds no credentials |
| `plan` | plans on pull requests, module tests | no Docker; read-only access |
| `terraform` | nightly plans and drift reports without Google sign-in | up to an hour, read-only access |
| `docker` | image and Terraform scans, ECS deploys | Docker |
| `build` | container builds and tests | Docker, more CPU |

`check` jobs use the `light` label, and `plan` jobs the `terraform` label, unless you
give them their own.

To send a class to any runner label, such as one of GitHub's larger runners:

```yaml
ci:
  runners:
    classes: { build: ubuntu-latest-8-core }
```

Jobs that can change things run on GitHub's runners, whatever you set here: applies,
releases, the sandbox cleanup, the access pull requests, and nightly jobs that sign in to
Google. Anyone who can push to a repo can edit the variables that hold these labels. To
run one of those on a machine of your own, name it in the workflow's `runner` input.

Public repos always use GitHub's runners, which are free for them. Anyone can open a
pull request there, so your own machines never run their jobs.

## Your own machines

- **Linux jobs on machines with Docker** (Windows, Mac or Linux, one or several):
  [runners/docker](../runners/docker/README.md). The simplest way to start.
- **macOS jobs, or a fresh virtual machine per job**:
  [runners/onprem](../runners/onprem/README.md).

### When none of your machines is free

Jobs don't get stuck when your machines are off, asleep or busy. A job that has
waited 5 minutes for one, or 1 minute when none is online, is moved to GitHub's runners,
and jobs that already passed aren't repeated. Running a job again by hand also uses GitHub's runners.

This needs `.github/workflows/runner-fallback.yml` from the starter in every repo
whose jobs can run on your machines, and the
[Jumpstart-sf app](monitoring.md#the-jumpstart-github-app) installed on those repos, with the
permissions it asks for. Without them, jobs wait for a machine; cancel the run and choose
**Re-run failed jobs** to move it yourself.

To use your machines from a workflow of your own:

```yaml
runs-on: ${{ fromJSON(github.run_attempt == 1 && vars.JUMPSTART_RUNNERS_FIRST_TRY || vars.JUMPSTART_RUNNERS || '{}').check || 'ubuntu-24.04' }}
```

## Turning on CodeBuild (hybrid)

1. Set `package: hybrid` and apply `foundation/aws-org`, which creates a `shared-ci`
   account, then `foundation/ci-runners`.
2. Open `connection_console_url` from the stack's outputs, signed in to `shared-ci`.
   Choose **Update pending connection**, and install or pick the AWS Connector for
   GitHub app on your organization. Give it only the repos in `github.repos`.
3. Set `ci.runners.codebuild.connected: true` and apply again.

Only the `light` class runs there: it has no Docker and a 15-minute limit. Terraform
never does. The runners have no AWS access of their own; jobs sign in the same way
they do on GitHub's.
