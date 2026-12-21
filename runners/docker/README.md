# Runners on one PC

GitHub Actions jobs in containers on a Windows or Linux PC that has Docker.
No Orchard, no VMs, no inbound port: the [bridge](../onprem/bridge.py) runs in
a container of its own, polls GitHub, and starts one fresh container per job.

Good for a small team's private repos, on a PC that is on while people work.
For Macs, several machines, or jobs that need Docker, use
[runners/onprem](../onprem/README.md).

## Which jobs

Give the PC the `check` and `plan` classes ([docs/runners.md](../../docs/runners.md)):
secret scans, plans, module tests, and your own builds and tests that ask for
the `check` label. They change nothing, so a job lost when the PC sleeps can
be run again.

- `docker` and `build` can't run here: a job gets no Docker, because control
  of Docker is control of the PC. The config refuses them.
- `light` and `terraform` could, but shouldn't: they hold release keys and
  write access, and the nightly jobs would wait for the PC.
- Public repos never run here. The config leaves the label out for them.

**When the PC is off or asleep,** its jobs wait in GitHub's queue and start
when it is back. GitHub cancels a job after 24 hours in the queue. To send
jobs back to GitHub's runners for longer, set `ci.runners.onprem.connected:
false` and merge.

## Set up

1. **Docker.** Docker Desktop on Windows (WSL 2, set to start when you sign
   in), or Docker Engine on Linux.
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
     "pools": {
       "pc": { "label": "jumpstart-pc", "os": "linux", "runtime": "docker",
               "cpu": 2, "memory_mb": 3072, "idle": 2, "max": 3 }
     }
   }
   ```
4. **Start it.** From this folder, in PowerShell:

   ```powershell
   $env:JUMPSTART_RUNNERS_DIR = "$HOME\.jumpstart-runners"
   docker compose up -d --build
   ```

   or in a Linux shell:

   ```sh
   JUMPSTART_RUNNERS_DIR=$HOME/.jumpstart-runners docker compose up -d --build
   ```

   The first start builds the job image, a few minutes. Follow it with
   `docker logs -f jumpstart-runner-controller`.
5. **Switch jobs over.** Once the org's Settings > Actions > Runners page
   shows idle `jumpstart-pc-...` runners, set this in `infra/jumpstart.yaml`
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

Keep the pool in both places the same. One pool belongs to one PC: a second
PC needs a pool of its own, or the two bridges remove each other's runners.

## Day to day

| To | Run |
| --- | --- |
| Pause (jobs already running finish) | `docker stop jumpstart-runner-controller` |
| Resume | `docker start jumpstart-runner-controller` |
| See what it does | `docker logs -f jumpstart-runner-controller` |
| Update the bridge | pull this repo, then step 4 again |
| Remove it | `docker compose down`, then `docker rmi jumpstart-runner jumpstart-runner-controller` and delete the GitHub App |

A pause survives a restart of the PC. The controller otherwise comes back
with Docker. It rebuilds the job image every two weeks, so the runner and its
packages stay current.

## Pool settings

`cpu` (2), `memory_mb` (3072), `idle` (1) and `max` (2) are per container and
per pool, with the defaults in brackets. The most the PC gives to CI is `max`
times `cpu` and `memory_mb`. On Windows all containers share Docker Desktop's
memory limit, half the PC's memory unless you changed it. `image` replaces
the job image with your own; it needs the runner in `/home/runner`.

## Security

- One job per container, then the container is deleted. The runner's
  registration works for one job.
- A job's container has no Docker socket, none of the PC's folders, no root,
  no capabilities, and can't reach other jobs' containers. It can reach the
  internet and, as any program on the PC can, your local network.
- Containers share a kernel, so this is a weaker wall than a VM. Only run
  repos here whose contributors you trust.
- The controller does control Docker, so it can control the PC. It runs only
  `bridge.py`, never a job, and reads the app's key from your folder. The key
  can add and remove runners and nothing else.
- Keep the PC's own updates on: jobs hold read-only cloud credentials while
  they run.
