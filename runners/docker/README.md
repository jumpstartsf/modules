# Runners in Docker

GitHub Actions jobs in Linux containers on a Windows PC, a Mac or a Linux box
that has Docker, or on several of them. No Orchard, no VMs, no inbound port.
GitHub is the orchestrator: it queues the jobs and hands each to any idle
runner with the right label. Each machine runs two things:

| | `jumpstart-runner-controller` | `jumpstart-runner` |
| --- | --- | --- |
| What | the [bridge](../onprem/bridge.py): polls GitHub, starts and removes runners | GitHub's runner and the tools jobs use |
| How many | one per machine, always on | a fresh container per job |
| Reads the app's key | yes, and never runs a job | no |

Good for a small team's private repos, on machines that are on while people
work. Jobs that need macOS itself (Xcode) or Docker need VMs instead:
[runners/onprem](../onprem/README.md). Both can run side by side, each with
its own pools.

## Which jobs

Give the pool the `check` and `plan` classes ([docs/runners.md](../../docs/runners.md)):
secret scans, plans, module tests, and your own builds and tests that ask for
the `check` label. They change nothing, so a job lost when a machine sleeps can
be run again.

- `docker` and `build` can't run here: a job gets no Docker, because control
  of Docker is control of the machine. The config refuses them.
- `light` and `terraform` could, but shouldn't: they hold release keys and
  write access, and the nightly jobs would wait for a machine to wake.
- Public repos never run here. The config leaves the label out for them.

**When every machine is off, asleep or busy,** a job waits 5 minutes and then
runs on GitHub's runners instead
([how](../../docs/runners.md#when-none-of-your-machines-is-free)). To skip that
wait when the machines will be off for days, set
`ci.runners.onprem.connected: false` and merge.

## Set up

1. **Runner GitHub App.** One permission, organization self-hosted runners
   (write), installed on the org. The setup guide makes it, or register it by
   hand. Note its app ID and installation ID.
2. **Config.** In `infra/jumpstart.yaml`, list the pool and your machines, and
   merge:

   ```yaml
   ci:
     runners:
       package: github-onprem
       onprem:
         github_app_id: 123
         github_app_installation_id: 456
         connected: false                    # true in step 4
         classes: { check: pc, plan: pc }
         pools:
           pc: { runtime: docker }           # 2 CPUs and 3 GB a job
         machines:
           desktop: { os: windows, max: 3 }
           mac: { os: macos }                # one idle runner, two jobs at once
   ```
3. **Each machine.** Its name shows in its runners' names on GitHub,
   `jumpstart-pc.desktop-...`.
   1. Docker: Docker Desktop on Windows (WSL 2) or a Mac, set to start when
      you sign in, or Docker Engine on Linux.
   2. A private key of its own, from the app's page > Private keys > Generate
      a private key. A lost machine is then one key to delete, and the others
      keep working. Save it as `.jumpstart-runners/runner-app.pem` in your
      home folder. On a Mac or Linux:

      ```sh
      mkdir -m 700 -p ~/.jumpstart-runners
      mv ~/Downloads/<the key>.private-key.pem ~/.jumpstart-runners/runner-app.pem
      ```

      On Windows, in PowerShell:

      ```powershell
      mkdir "$HOME\.jumpstart-runners"
      mv "$HOME\Downloads\<the key>.private-key.pem" "$HOME\.jumpstart-runners\runner-app.pem"
      ```
   3. The machine's two commands, `build` and `run`. The `foundation/github`
      stack prints them as `runner_machines`, and Jumpstart's app shows them on
      the CI tab. They are the same in PowerShell and a Mac or Linux shell:

      ```sh
      docker build --pull -t jumpstart-runner-controller -f docker/controller.Dockerfile https://github.com/jumpstartsf/modules.git#v1:runners
      docker run -d --name jumpstart-runner-controller --restart unless-stopped --stop-timeout 60 -v /var/run/docker.sock:/var/run/docker.sock -v "$HOME/.jumpstart-runners:/config:ro" jumpstart-runner-controller --org acme --app 123 --installation 456 --machine desktop --pool "pc:cpu=2,memory_mb=3072,idle=1,max=3"
      ```

      The first start builds the job image, a few minutes. Follow it with
      `docker logs -f jumpstart-runner-controller`.
4. **Switch jobs over.** Once the org's Settings > Actions > Runners page
   shows an idle runner, set `connected: true` and merge.

## Several machines

They share the pool: GitHub gives each job to whichever has an idle runner,
and if one is off the others carry on. To add one, add it under `machines`
and do step 3 there.

A Mac that sleeps loses the job it was running, so turn on System Settings >
Energy > Prevent automatic sleeping when the display is off, or on a laptop
the same under Battery > Options.

Apple silicon Macs run arm64 containers and most PCs x64, so jobs in a shared
pool must work on both. Jumpstart's own `check` jobs do. A build whose output
you deploy may not: keep it off a mixed pool.

Every machine polls GitHub every 5 seconds, about 720 of the 5,000 API calls
an app gets an hour. Up to five machines per app is fine.

## Day to day

| To | Run |
| --- | --- |
| Pause (jobs already running finish) | `docker stop jumpstart-runner-controller` |
| Resume | `docker start jumpstart-runner-controller` |
| See what it does | `docker logs -f jumpstart-runner-controller` |
| Update it, or change its limits | its `build` command, `docker stop jumpstart-runner-controller`, `docker rm jumpstart-runner-controller`, then its `run` command |
| Remove it | `docker stop` and `docker rm` it, `docker rmi jumpstart-runner jumpstart-runner-controller`, then delete its key on the app's page and its line under `machines` |

A pause survives a restart of the machine. The controller otherwise comes back
with Docker. It rebuilds the job image every two weeks, so the runner and its
packages stay current.

## Limits

`cpu` (2) and `memory_mb` (3072) are per job and belong to the pool. `idle` (1)
and `max` (2) are per machine: set them on the machine, or on the pool for all
of them. Defaults are in brackets. The most a machine gives to CI is `max`
times `cpu` and `memory_mb`. On Windows and Macs all containers share
Docker Desktop's memory limit (Settings > Resources), half the machine's
memory unless you changed it.

## Security

- One job per container, then the container is deleted. The runner's
  registration works for one job.
- A job's container has no Docker socket, none of the machine's folders, no root,
  no capabilities, and can't reach other jobs' containers. It can reach the
  internet and, as any program on the machine can, your local network.
- Containers share a kernel, so this is a weaker wall than a VM. Only run
  repos here whose contributors you trust.
- The controller does control Docker, so it can control the machine. It runs only
  `bridge.py`, never a job, and reads the app's key from your folder. The key
  can add and remove runners and nothing else.
- Keep the machine's own updates on: jobs hold read-only cloud credentials while
  they run.
