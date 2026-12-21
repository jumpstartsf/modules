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

**When every machine is off or asleep,** jobs wait in GitHub's queue and start
when one is back. GitHub cancels a job after 24 hours in the queue. To send
jobs back to GitHub's runners for longer, set `ci.runners.onprem.connected:
false` and merge.

## Set up

1. **Docker.** Docker Desktop on Windows (WSL 2) or a Mac, set to start when
   you sign in, or Docker Engine on Linux.
2. **Runner GitHub App.** One permission, organization self-hosted runners
   (write), installed on the org. The setup guide makes it, or register it by
   hand. Note its app ID and installation ID, and download its private key.
3. **Settings.** In a folder outside any repo, readable only by you, put the
   key as `runner-app.pem`, and `jumpstart-runners.json`: the output of
   `terraform output -json onprem_bridge` in `infra/foundation/ci-runners`,
   or by hand:

   ```json
   {
     "github_org": "acme",
     "github_app_id": 123,
     "github_app_installation_id": 456,
     "machine": "desktop",
     "pools": {
       "pc": { "label": "jumpstart-pc", "os": "linux", "runtime": "docker",
               "cpu": 2, "memory_mb": 3072, "idle": 2, "max": 3 }
     }
   }
   ```

   `machine` is a short name you add for this machine. It shows in the
   runners' names on GitHub, `jumpstart-pc.desktop-...`. Without it the
   bridge uses a few characters from Docker's own ID.
4. **Start it.** From this folder, in PowerShell:

   ```powershell
   $env:JUMPSTART_RUNNERS_DIR = "$HOME\.jumpstart-runners"
   docker compose up -d --build
   ```

   or in a Mac or Linux shell:

   ```sh
   JUMPSTART_RUNNERS_DIR=$HOME/.jumpstart-runners docker compose up -d --build
   ```

   The first start builds the job image, a few minutes. Follow it with
   `docker logs -f jumpstart-runner-controller`.
5. **Switch jobs over.** Once the org's Settings > Actions > Runners page
   shows idle `jumpstart-pc.<machine>-...` runners, set this in `infra/jumpstart.yaml`
   and merge:

   ```yaml
   ci:
     runners:
       package: github-onprem
       onprem:
         github_app_id: 123
         github_app_installation_id: 456
         connected: true
         classes: { check: pc, plan: pc }
         pools:
           pc: { runtime: docker, idle: 2, max: 3 }
   ```

The pool's name, label and runtime must match in both places. `cpu`,
`memory_mb`, `idle` and `max` are each machine's own: what counts is its
`jumpstart-runners.json`.

## Add a machine

A second machine that serves the same pool shares its jobs: GitHub gives each
one to whichever has an idle runner, and if one is off the others carry on.
Nothing changes in `jumpstart.yaml`.

1. Do steps 1, 3 and 4 there, with the same app and pool and another
   `machine` name. Set `idle` and `max` for what that machine can spare.
2. Give it a private key of its own: the app's page > Private keys >
   Generate a private key. Then a lost machine is one key to delete, and the
   others keep working.

On a Mac, keep the folder private with `chmod 700 ~/.jumpstart-runners`. A Mac
that sleeps loses the job it was running, so turn on System Settings > Energy >
Prevent automatic sleeping when the display is off, or on a laptop the same
under Battery > Options.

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
| Update the bridge | pull this repo, then step 4 again |
| Remove it | `docker compose down`, then `docker rmi jumpstart-runner jumpstart-runner-controller` and delete the GitHub App |

A pause survives a restart of the machine. The controller otherwise comes back
with Docker. It rebuilds the job image every two weeks, so the runner and its
packages stay current.

## Pool settings

`cpu` (2) and `memory_mb` (3072) are per container, `idle` (1) and `max` (2)
per machine, with the defaults in brackets. The most a machine gives to CI is
`max` times `cpu` and `memory_mb`. On Windows and Macs all containers share
Docker Desktop's memory limit (Settings > Resources), half the machine's
memory unless you changed it. `image` replaces
the job image with your own; it needs the runner in `/home/runner`.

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
