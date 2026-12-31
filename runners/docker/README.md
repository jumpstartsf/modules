# Runners in Docker

Run your GitHub Actions jobs on a Windows PC, a Mac or a Linux box that has Docker, or on
several of them. Each job gets a fresh container that is deleted when it ends. There is
nothing else to install and no inbound port to open.

It's a good fit for a small team's private repos, on machines that are on while people work.
For macOS jobs (Xcode) or jobs that need Docker themselves, use
[runners/onprem](../onprem/README.md). Both can run side by side.

Each machine runs two things:

| | `jumpstart-runner-controller` | `jumpstart-runner` |
| --- | --- | --- |
| What | Starts and removes runners | GitHub's runner and the tools jobs use |
| How many | One per machine, always on | A fresh container per job |

## Which jobs

Give your machines the `check` and `plan` [classes](../../docs/runners.md#job-classes): secret
scans, pull requests' plans, module tests, and any builds and tests of your own that use the
`check` label. They change nothing, so a job lost when a machine sleeps can simply run again.

- `docker` and `build` can't run here, because jobs get no access to Docker.
- Plans get read-only credentials to your cloud, and can read Terraform's state, which holds in
  clear any secret Terraform manages. Leave `plan` out if you don't trust the machine with that.
- `light` and `terraform` are best left on GitHub: they hold release keys and write access,
  and nightly jobs would wait for a machine to wake.
- Public repos never run here.

**When every machine is off, asleep or busy,** a job waits up to 5 minutes and then runs on GitHub's
runners instead ([how](../../docs/runners.md#when-none-of-your-machines-is-free)). To skip the
wait when the machines will be off for days, set `ci.runners.onprem.connected: false` and
merge.

## Set up

You need [your GitHub access app](../../docs/github-access.md) first. It adds and removes each machine's own
runners, so no GitHub key is on the machine.

1. **Prepare each machine.** Install Docker: Docker Desktop on Windows (WSL 2) or a Mac, set to start when you
   sign in, or Docker Engine on Linux. Then run these two, in PowerShell or a Mac or Linux shell. Give the
   machine a name in place of `desktop`:

   ```sh
   docker build --pull -t jumpstart-runner-controller -f docker/controller.Dockerfile https://github.com/jumpstartsf/modules.git#v1:runners
   docker run --rm -v "$HOME/.jumpstart-runners:/config" --entrypoint python3 jumpstart-runner-controller /app/machine.py new /config desktop
   ```

   The second one makes the machine's own key, which stays there, and prints its certificate: one long line that
   isn't a secret.
2. **Config.** In `infra/jumpstart.yaml`, list the pool and your machines with their certificates, and merge:

   ```yaml
   ci:
     runners:
       package: github-onprem
       onprem:
         connected: false                    # true in step 4
         classes: { check: pc, plan: pc }
         pools:
           pc: { runtime: docker }           # 2 CPUs and 3 GB a job
         machines:
           desktop: { os: windows, max: 3, certificate: MIIB... }
           mac: { os: macos, certificate: MIIB... }   # one idle runner, two jobs at once
   ```
3. **Start each machine.** Run its `run` command. The `foundation/github` stack prints it in its `runner_machines`
   output once the merge is applied:

   ```sh
   docker run -d --name jumpstart-runner-controller --restart unless-stopped --stop-timeout 60 -v /var/run/docker.sock:/var/run/docker.sock -v "$HOME/.jumpstart-runners:/config:ro" jumpstart-runner-controller --org acme --access "us-west-2,arn:aws:rolesanywhere:..." --machine desktop --pool "pc:cpu=2,memory_mb=3072,idle=1,max=3"
   ```

   The first start builds the job image, which takes a few minutes. Follow it with
   `docker logs -f jumpstart-runner-controller`.
4. **Switch jobs over.** Once your organization's Settings > Actions > Runners page shows an
   idle runner, set `connected: true` and merge.

## Several machines

Machines share the pool, and if one is off the others carry on. To add one, do steps 1 to 3
there. Up to five machines is fine.

A Mac that sleeps loses the job it was running, so turn on System Settings > Energy > Prevent
automatic sleeping when the display is off, or on a laptop the same under Battery > Options.

Apple silicon Macs run arm64 containers and most PCs x64, so jobs in a shared pool must work on
both. Jumpstart's own `check` jobs do. If you deploy what a job builds, keep it off a mixed pool.

## Your local network

Jobs reach the internet, and nothing else: not the machine itself, not other devices on its network, and not
your VPN or Tailscale. The controller sets the firewall rules for that before the first job, and again every hour. On
Windows and Macs they are inside Docker Desktop, so nothing changes for your other programs or containers.

Where it can't set them, it starts no job and its log says why. Then, or when a job needs something on your network,
such as a proxy or a package mirror, let that machine's jobs reach it:

```yaml
machines:
  desktop: { os: windows, max: 3, certificate: MIIB..., local_network: true }
```

Merge, and start the machine again with its new `run` command.

## Day to day

| To | Run |
| --- | --- |
| Pause (jobs already running finish) | `docker stop jumpstart-runner-controller` |
| Resume | `docker start jumpstart-runner-controller` |
| See what it does | `docker logs -f jumpstart-runner-controller` |
| Update it, or change its limits | its `build` command, `docker stop jumpstart-runner-controller`, `docker rm jumpstart-runner-controller`, then its `run` command |
| Remove it | `docker stop` and `docker rm` it, `docker rmi jumpstart-runner jumpstart-runner-controller`, then delete its `.jumpstart-runners` folder and its line under `machines` |
| Shut out a lost machine | delete its line under `machines` and merge. Within 15 minutes of that apply it can add no runner. Then remove its runners in your organization's Settings > Actions > Runners |

It starts again with Docker unless you paused it, and rebuilds the job image every two weeks to
stay up to date.

## Moving from a GitHub App for runners

Setups from before this have a GitHub App only for runners, with its key on each machine. They keep working.
To change over, machine by machine:

1. Run its `build` command, then its `key` command, both in the `runner_machines` output, and add what it
   prints as the machine's `certificate`. Merge.
2. `docker stop jumpstart-runner-controller`, `docker rm jumpstart-runner-controller`, and run its new `run`
   command. Your organization's Settings > Actions > Runners page shows its runners again within a minute.
3. After the last machine, remove `github_app_id` and `github_app_installation_id`, delete
   `.jumpstart-runners/runner-app.pem` on each, and delete the app in your organization's
   Settings > GitHub Apps.

## Moving to `add_runner`

In setups from before modules v1.57, each machine gets a token that adds and removes any runner of your
organization. With `add_runner` a machine gets no such token, and can only add its own runners, for its pools' labels.
To change over:

1. On each machine, run its `build` command.
2. In `infra/foundation/github-access/main.tf`, take over `for_machines` from the
   [starter](../../starter/infra/foundation/github-access/main.tf), and merge.
3. Once that is applied, `docker stop jumpstart-runner-controller`, `docker rm jumpstart-runner-controller`, and run
   each machine's new `run` command. Until you do, its jobs run on GitHub's runners.

## Limits

| Setting | Default | Set it on | Meaning |
| --- | --- | --- | --- |
| `cpu` | 2 | the pool | CPUs per job |
| `memory_mb` | 3072 | the pool | Memory per job |
| `idle` | 1 | the machine or the pool | Runners kept waiting on each machine |
| `max` | 2 | the machine or the pool | Jobs at once on each machine |

The most a machine gives to CI is `max` times `cpu` and `memory_mb`. On Windows and Macs, all
containers share Docker Desktop's memory limit (Settings > Resources), half the machine's memory
unless you changed it.

## What jobs share

Jobs would otherwise each download the same tools, which takes more of the machine's CPU than most
of what they do with them. So they share one copy in a Docker volume, `jumpstart-cache`:

| What | From |
| --- | --- |
| Terraform's providers (the AWS one is 800 MB unpacked) | Terraform's registry |
| Terraform | releases.hashicorp.com |
| Node, when a workflow uses `actions/setup-node` | nodejs.org |
| GitHub actions pinned to a commit | github.com |

There is nothing to set up. When a job is done, the controller sees which of these it used, and
starts a small container (`runner-cache`, 1 CPU) that downloads the ones not in the volume yet and
checks them against their published checksums. An action has none, and is named by its commit. The
next job takes them from there. One no job used for 30 days is deleted. Node is downloaded again
every 30 days, so jobs get its new releases. The volume never holds more
than 5 GB: what went unused longest makes room. Nothing is added when less than 5 GB of disk is free.
To start over, stop the controller, wait for its jobs, run `docker volume rm jumpstart-cache` and start
it again.

## Security

- Each container runs one job, then is deleted.
- Jobs can read the volume they share but never write to it, so no job can change what
  another one runs.
- A job has no root, no Docker, and none of the machine's files, and can't reach other jobs or
  [your local network](#your-local-network).
- Containers separate jobs less strictly than virtual machines do, so only run repos here whose
  contributors you trust.
- The controller can control Docker, and so the machine. It never runs a job. Its key signs in to
  AWS as a role that can only add and remove this machine's runners, for its pools' labels. A job never sees it.
- Keep the machine's own updates on.
